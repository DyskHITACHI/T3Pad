import Foundation
import Observation

typealias KeychainService = KeychainStore

struct ProviderCatalogCacheEntry: Codable, Sendable {
    var syncedModels: [String]
    var customBaseURL: String
    var customModelID: String
    var lastSyncedAt: Date?
    var lastError: String?
}

struct ModelCatalogCacheDisk: Codable, Sendable {
    var entries: [String: ProviderCatalogCacheEntry]
    var autoFailoverEnabled: Bool
    var lastGlobalSyncAt: Date?
}

actor ModelCatalogFetcher {
    static let shared = ModelCatalogFetcher()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()

    func fetchModels(for provider: AIProvider, baseURL: String, apiKey: String) async throws -> [String] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let effectiveBase = trimmedBase.isEmpty ? provider.defaultBaseURL : trimmedBase

        switch provider.apiFormat {
        case .gemini:
            var components = URLComponents(string: "\(effectiveBase)/models")
            components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = components?.url else {
                throw URLError(.badURL)
            }
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw LLMClientError.httpError(status, String(decoding: data, as: UTF8.self))
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json["models"] as? [[String: Any]] else {
                return []
            }
            return models.compactMap { entry -> String? in
                guard let name = entry["name"] as? String else { return nil }
                let methods = entry["supportedGenerationMethods"] as? [String] ?? []
                if !methods.isEmpty && !methods.contains("generateContent") {
                    return nil
                }
                return name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name
            }

        case .openAICompatible:
            guard let url = URL(string: "\(effectiveBase)/models") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            for (k, v) in provider.extraHeaders {
                req.setValue(v, forHTTPHeaderField: k)
            }
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw LLMClientError.httpError(status, String(decoding: data, as: UTF8.self))
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                return []
            }
            return items.compactMap { $0["id"] as? String }

        case .anthropic:
            guard let url = URL(string: "\(effectiveBase)/models") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url)
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw LLMClientError.httpError(status, String(decoding: data, as: UTF8.self))
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                return []
            }
            return items.compactMap { $0["id"] as? String }
        }
    }
}

@Observable
@MainActor
final class ModelCatalogService {
    var entries: [AIProvider: ProviderCatalogCacheEntry] = [:]
    var autoFailoverEnabled: Bool = true
    var lastGlobalSyncAt: Date?
    var isSyncing: Bool = false

    private let maxCacheAgeSeconds: TimeInterval = 6 * 60 * 60

    private var cacheFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        return appSupport.appendingPathComponent("model_catalog_cache.json")
    }

    init() {
        loadCacheFromDisk()
    }

    func baseURL(for provider: AIProvider) -> String {
        let saved = entries[provider]?.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? provider.defaultBaseURL : saved
    }

    func customModelID(for provider: AIProvider) -> String {
        entries[provider]?.customModelID ?? ""
    }

    func setCustomConfig(for provider: AIProvider, baseURL: String, customModelID: String) {
        var entry = entries[provider] ?? ProviderCatalogCacheEntry(
            syncedModels: [],
            customBaseURL: provider.defaultBaseURL,
            customModelID: "",
            lastSyncedAt: nil,
            lastError: nil
        )
        entry.customBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.customModelID = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[provider] = entry
        saveCacheToDisk()
    }

    func availableModels(for provider: AIProvider) -> [String] {
        let entry = entries[provider]
        var merged: [String] = []
        var seen = Set<String>()

        let appendUnique: (String) -> Void = { candidate in
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { return }
            seen.insert(trimmed)
            merged.append(trimmed)
        }

        if let custom = entry?.customModelID {
            appendUnique(custom)
        }
        for synced in entry?.syncedModels ?? [] {
            appendUnique(synced)
        }
        for fallback in provider.suggestedModels {
            appendUnique(fallback)
        }
        return merged
    }

    func lastSyncedDate(for provider: AIProvider) -> Date? {
        entries[provider]?.lastSyncedAt
    }

    func syncAllConfiguredProvidersIfStale() async {
        let now = Date()
        let isStale = lastGlobalSyncAt.map { now.timeIntervalSince($0) > maxCacheAgeSeconds } ?? true
        if isStale {
            await syncAllConfiguredProviders(force: false)
        }
    }

    func syncAllConfiguredProviders(force: Bool = true) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let now = Date()
        for provider in AIProvider.allCases {
            guard let apiKey = await KeychainStore.shared.loadSecret(for: provider.keychainKey),
                  !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }

            if !force,
               let last = entries[provider]?.lastSyncedAt,
               now.timeIntervalSince(last) <= maxCacheAgeSeconds {
                continue
            }

            await syncSingleProvider(provider, apiKey: apiKey)
        }
        lastGlobalSyncAt = Date()
        saveCacheToDisk()
    }

    func syncProviderIfConfigured(_ provider: AIProvider) async {
        guard let apiKey = await KeychainStore.shared.loadSecret(for: provider.keychainKey),
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        await syncSingleProvider(provider, apiKey: apiKey)
        lastGlobalSyncAt = Date()
        saveCacheToDisk()
    }

    private func syncSingleProvider(_ provider: AIProvider, apiKey: String) async {
        let currentBaseURL = baseURL(for: provider)
        var entry = entries[provider] ?? ProviderCatalogCacheEntry(
            syncedModels: [],
            customBaseURL: currentBaseURL,
            customModelID: "",
            lastSyncedAt: nil,
            lastError: nil
        )

        do {
            let fetched = try await ModelCatalogFetcher.shared.fetchModels(
                for: provider,
                baseURL: currentBaseURL,
                apiKey: apiKey
            )
            if !fetched.isEmpty {
                entry.syncedModels = fetched
            }
            entry.lastSyncedAt = Date()
            entry.lastError = nil
        } catch {
            entry.lastError = error.localizedDescription
        }
        entries[provider] = entry
    }

    func saveCacheToDisk() {
        var encodedEntries: [String: ProviderCatalogCacheEntry] = [:]
        for (provider, entry) in entries {
            encodedEntries[provider.rawValue] = entry
        }
        let disk = ModelCatalogCacheDisk(
            entries: encodedEntries,
            autoFailoverEnabled: autoFailoverEnabled,
            lastGlobalSyncAt: lastGlobalSyncAt
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(disk) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }

    private func loadCacheFromDisk() {
        guard FileManager.default.fileExists(atPath: cacheFileURL.path),
              let data = try? Data(contentsOf: cacheFileURL) else {
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let disk = try? decoder.decode(ModelCatalogCacheDisk.self, from: data) else {
            return
        }
        var loaded: [AIProvider: ProviderCatalogCacheEntry] = [:]
        for (key, value) in disk.entries {
            if let provider = AIProvider(rawValue: key) {
                loaded[provider] = value
            }
        }
        entries = loaded
        autoFailoverEnabled = disk.autoFailoverEnabled
        lastGlobalSyncAt = disk.lastGlobalSyncAt
    }
}
