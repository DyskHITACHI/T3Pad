import Foundation

enum T3BridgeError: LocalizedError, Sendable {
    case missingHostURL
    case missingAuthToken
    case serverError(Int, String)

    var errorDescription: String? {
        switch self {
        case .missingHostURL:
            return "Nie skonfigurowano adresu mostka T3 Code (np. http://192.168.0.131:8787)."
        case .missingAuthToken:
            return "Urządzenie nie zostało jeszcze sparowane z komputerem PC."
        case .serverError(let code, let message):
            return "Błąd mostka PC (\(code)): \(message)"
        }
    }
}

actor T3HostBridgeClient {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: config)
    }

    func normalizedBaseURL(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "" }
        if !cleaned.hasPrefix("http://") && !cleaned.hasPrefix("https://") {
            cleaned = "http://\(cleaned)"
        }
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned
    }

    func pair(baseURL: String, pin: String) async throws -> BridgePairResponse {
        let base = normalizedBaseURL(baseURL)
        guard let url = URL(string: "\(base)/api/pair") else {
            throw T3BridgeError.missingHostURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["pin": pin.trimmingCharacters(in: .whitespacesAndNewlines)])
        return try await decode(BridgePairResponse.self, request: request)
    }

    func bootstrap(baseURL: String, token: String) async throws -> BridgeBootstrapResponse {
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/bootstrap", token: token)
        return try await decode(BridgeBootstrapResponse.self, request: request)
    }

    func fetchThreads(baseURL: String, token: String) async throws -> [T3SyncedThread] {
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/threads", token: token)
        let resp = try await decode(BridgeThreadListResponse.self, request: request)
        return resp.threads
    }

    func fetchMessages(baseURL: String, token: String, threadId: String) async throws -> [T3SyncedMessage] {
        let safeId = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/threads/\(safeId)", token: token)
        let resp = try await decode(BridgeThreadMessagesResponse.self, request: request)
        return resp.messages
    }

    func sendMessage(baseURL: String, token: String, threadId: String, message: String, mode: String = "auto") async throws {
        var request = try authorizedRequest(baseURL: baseURL, path: "/api/threads/\(threadId)/send", token: token, method: "POST")
        let payload: [String: String] = ["message": message, "mode": mode]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        _ = try await rawData(request: request)
    }

    func configureThread(
        baseURL: String,
        token: String,
        threadId: String,
        account: T3AccountSession,
        modelId: String,
        thinkingLevel: ThinkingLevel
    ) async throws {
        var request = try authorizedRequest(baseURL: baseURL, path: "/api/threads/\(threadId)/configure", token: token, method: "POST")
        let modelSelection: [String: Any] = [
            "provider": account.driverKind,
            "instanceId": account.providerInstanceId,
            "model": modelId,
            "options": thinkingLevel.providerOptions(for: account.driverKind)
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: ["modelSelection": modelSelection])
        _ = try await rawData(request: request)
    }

    func organizeThread(baseURL: String, token: String, threadId: String, action: String) async throws {
        var request = try authorizedRequest(baseURL: baseURL, path: "/api/threads/\(threadId)/organize", token: token, method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["action": action])
        _ = try await rawData(request: request)
    }

    func fetchUsage(baseURL: String, token: String, days: Int, provider: String) async throws -> UsageAnalyticsData {
        let safeProvider = provider.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "all"
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/usage?days=\(days)&provider=\(safeProvider)", token: token)
        return try await decode(UsageAnalyticsData.self, request: request)
    }

    func fetchProjectFiles(baseURL: String, token: String, projectId: String, subPath: String = "") async throws -> BridgeProjectFilesResponse {
        var path = "/api/projects/\(projectId)/files"
        if !subPath.isEmpty, let encoded = subPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "?path=\(encoded)"
        }
        let request = try authorizedRequest(baseURL: baseURL, path: path, token: token)
        return try await decode(BridgeProjectFilesResponse.self, request: request)
    }

    func fetchRemoteFileContent(baseURL: String, token: String, projectId: String, relativePath: String) async throws -> String {
        let encoded = relativePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? relativePath
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/projects/\(projectId)/file?path=\(encoded)", token: token)
        let resp = try await decode(BridgeRemoteFileContentResponse.self, request: request)
        return resp.content
    }

    func fetchProjectGitDiff(baseURL: String, token: String, projectId: String) async throws -> BridgeGitDiffResponse {
        let request = try authorizedRequest(baseURL: baseURL, path: "/api/projects/\(projectId)/diff", token: token)
        return try await decode(BridgeGitDiffResponse.self, request: request)
    }

    private func authorizedRequest(baseURL: String, path: String, token: String, method: String = "GET") throws -> URLRequest {
        let base = normalizedBaseURL(baseURL)
        guard !base.isEmpty, let url = URL(string: "\(base)\(path)") else {
            throw T3BridgeError.missingHostURL
        }
        guard !token.isEmpty else {
            throw T3BridgeError.missingAuthToken
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func rawData(request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw T3BridgeError.serverError(http.statusCode, msg)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, request: URLRequest) async throws -> T {
        let data = try await rawData(request: request)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
