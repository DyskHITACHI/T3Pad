import Foundation

actor OAuthSessionService {
    static let shared = OAuthSessionService()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private static let knownInstanceOrder = [
        "antigravity_2",
        "antigravity",
        "antigravity_3",
        "codex",
        "codex_2",
        "claudeAgent"
    ]

    private func keychainKey(for providerInstanceId: String) -> String {
        "t3pad.key.oauth.\(providerInstanceId)"
    }

    func saveSyncedSessions(_ sessions: [OAuthTokenCredential]) async {
        for incoming in sessions {
            if let existing = await loadCredential(for: incoming.providerInstanceId) {
                var merged = incoming
                if let existingDate = parseExpiryDate(existing.expiresAt),
                   let incomingDate = parseExpiryDate(incoming.expiresAt),
                   existingDate > incomingDate && !existing.accessToken.isEmpty {
                    merged.accessToken = existing.accessToken
                    merged.expiresAt = existing.expiresAt
                }
                if merged.refreshToken.isEmpty {
                    merged.refreshToken = existing.refreshToken
                }
                if merged.clientId.isEmpty {
                    merged.clientId = existing.clientId
                }
                if merged.clientSecret.isEmpty {
                    merged.clientSecret = existing.clientSecret
                }
                await persistCredential(merged)
            } else {
                await persistCredential(incoming)
            }
        }
    }

    func persistCredential(_ credential: OAuthTokenCredential) async {
        guard let data = try? JSONEncoder().encode(credential),
              let jsonStr = String(data: data, encoding: .utf8) else { return }
        try? await KeychainStore.shared.saveSecret(jsonStr, for: keychainKey(for: credential.providerInstanceId))
    }

    func loadCredential(for providerInstanceId: String) async -> OAuthTokenCredential? {
        guard let raw = await KeychainStore.shared.loadSecret(for: keychainKey(for: providerInstanceId)),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(OAuthTokenCredential.self, from: data) else {
            return nil
        }
        return decoded
    }

    func allStoredCredentials() async -> [OAuthTokenCredential] {
        var result: [OAuthTokenCredential] = []
        for instId in Self.knownInstanceOrder {
            if let cred = await loadCredential(for: instId),
               (!cred.accessToken.isEmpty || !cred.refreshToken.isEmpty) {
                result.append(cred)
            }
        }
        return result
    }

    func availableAccountBadges() async -> Set<String> {
        let all = await allStoredCredentials()
        return Set(all.map(\.accountBadge))
    }

    func validCredential(for providerInstanceId: String, forceRefresh: Bool = false) async -> OAuthTokenCredential? {
        guard var cred = await loadCredential(for: providerInstanceId) else {
            return nil
        }
        let needsRefresh = forceRefresh || cred.accessToken.isEmpty || isExpiringSoon(cred.expiresAt)
        if needsRefresh && !cred.refreshToken.isEmpty {
            if let refreshed = await refreshAccessToken(for: cred) {
                cred = refreshed
                await persistCredential(cred)
            }
        }
        return cred.accessToken.isEmpty ? nil : cred
    }

    func firstFallbackCredential(matchingDriver driverKind: String? = nil, excluding excludedInstanceIDs: Set<String>) async -> OAuthTokenCredential? {
        let candidates = await allStoredCredentials().filter { !excludedInstanceIDs.contains($0.providerInstanceId) }
        let ordered = driverKind == nil
            ? candidates
            : candidates.filter { $0.driverKind == driverKind } + candidates.filter { $0.driverKind != driverKind }

        for item in ordered {
            if let valid = await validCredential(for: item.providerInstanceId) {
                return valid
            }
        }
        return nil
    }

    private func refreshAccessToken(for credential: OAuthTokenCredential) async -> OAuthTokenCredential? {
        let endpointStr: String
        if !credential.tokenEndpoint.isEmpty {
            endpointStr = credential.tokenEndpoint
        } else {
            switch credential.driverKind {
            case "codex":
                endpointStr = "https://auth.openai.com/oauth/token"
            case "claudeAgent":
                endpointStr = "https://console.anthropic.com/v1/oauth/token"
            default:
                endpointStr = "https://oauth2.googleapis.com/token"
            }
        }
        guard let url = URL(string: endpointStr) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        if credential.driverKind == "codex" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: String] = [
                "grant_type": "refresh_token",
                "refresh_token": credential.refreshToken,
                "client_id": credential.clientId.isEmpty ? "app_EMoamEEZ73f0CkXaXp7hrann" : credential.clientId
            ]
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        } else {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var pairs: [(String, String)] = [
                ("grant_type", "refresh_token"),
                ("refresh_token", credential.refreshToken)
            ]
            if !credential.clientId.isEmpty {
                pairs.append(("client_id", credential.clientId))
            }
            if !credential.clientSecret.isEmpty {
                pairs.append(("client_secret", credential.clientSecret))
            }
            let encoded = pairs.map { k, v in
                let ek = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
                let ev = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
                return "\(ek)=\(ev)"
            }.joined(separator: "&")
            request.httpBody = encoded.data(using: .utf8)
        }

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newAccess = json["access_token"] as? String, !newAccess.isEmpty else {
            return nil
        }

        var updated = credential
        updated.accessToken = newAccess
        if let newRefresh = json["refresh_token"] as? String, !newRefresh.isEmpty {
            updated.refreshToken = newRefresh
        }
        let ttl = (json["expires_in"] as? Double) ?? 3500
        let expDate = Date().addingTimeInterval(max(60, ttl))
        updated.expiresAt = ISO8601DateFormatter().string(from: expDate)
        return updated
    }

    private func isExpiringSoon(_ expiresAt: String) -> Bool {
        guard let date = parseExpiryDate(expiresAt) else { return false }
        return date.timeIntervalSinceNow < 90
    }

    private func parseExpiryDate(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let epoch = Double(trimmed) {
            let seconds = epoch > 10_000_000_000 ? epoch / 1000.0 : epoch
            return Date(timeIntervalSince1970: seconds)
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: trimmed)
    }
}
