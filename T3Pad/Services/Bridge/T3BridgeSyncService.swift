import Foundation
import Observation

@Observable
@MainActor
final class T3BridgeSyncService {
    static let bridgeURLDefaultsKey = "t3pad.bridge.hostURL"
    static let bridgeTokenKeychainKey = "t3pad.key.bridge_token"
    static let favoritesDefaultsKey = "t3pad.bridge.favoriteModels"
    static let threadThinkingDefaultsKey = "t3pad.bridge.threadThinking"

    private let client = T3HostBridgeClient()
    private var pollingTask: Task<Void, Never>?
    private var previouslyRunningThreadIDs: Set<String> = []

    var hostURLString: String {
        didSet { UserDefaults.standard.set(hostURLString, forKey: Self.bridgeURLDefaultsKey) }
    }

    var isPaired: Bool = false
    var isConnected: Bool = false
    var isSyncing: Bool = false
    var hostName: String = "Mango"
    var statusMessage: String = "Gotowy do sparowania z komputerem PC"
    var lastError: String?

    var accounts: [T3AccountSession] = T3AccountSession.defaultRoster
    var selectedAccount: T3AccountSession = T3AccountSession.defaultRoster[1] // A2 default
    var syncedOAuthBadges: Set<String> = []
    var rosterModels: [T3RosterModel] = T3RosterModel.fallbackRoster
    var favoriteModelIDs: Set<String> = ["gemini-4-hydrogen", "gemini-4-neon", "gpt-6-luna", "claude-opus-5-5"]
    var selectedModelID: String = "gemini-4-hydrogen"
    var selectedThinkingLevel: ThinkingLevel = .high

    var projects: [T3SyncedProject] = []
    var threads: [T3SyncedThread] = []
    var selectedThreadId: String?
    var selectedThreadMessages: [T3SyncedMessage] = []

    var selectedProjectId: String?
    var remoteCurrentPath: String = ""
    var remoteFiles: [T3RemoteFileEntry] = []
    var remotePreviewFilename: String?
    var remotePreviewContent: String?
    var remoteDiff: String = ""
    var remoteChangedFiles: [String] = []

    var usageData: UsageAnalyticsData?

    init() {
        let savedURL = UserDefaults.standard.string(forKey: Self.bridgeURLDefaultsKey) ?? "http://192.168.0.131:8787"
        self.hostURLString = savedURL
        if let favArray = UserDefaults.standard.array(forKey: Self.favoritesDefaultsKey) as? [String] {
            self.favoriteModelIDs = Set(favArray)
        }
    }

    func restoreAndStartPolling() async {
        syncedOAuthBadges = await OAuthSessionService.shared.availableAccountBadges()
        let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey) ?? ""
        isPaired = !token.isEmpty
        if isPaired {
            await syncAll()
            startPollingLoop()
        }
    }

    func pairWithHost(url: String, pin: String) async {
        hostURLString = url
        lastError = nil
        isSyncing = true
        defer { isSyncing = false }

        do {
            let response = try await client.pair(baseURL: url, pin: pin)
            try await KeychainStore.shared.saveSecret(response.token, for: Self.bridgeTokenKeychainKey)
            isPaired = true
            isConnected = true
            hostName = response.hostName
            statusMessage = "Połączono z \(response.hostName) (Zero-Reauth aktywne)"
            await syncAll()
            startPollingLoop()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Błąd parowania"
        }
    }

    func disconnect() async {
        pollingTask?.cancel()
        pollingTask = nil
        try? await KeychainStore.shared.deleteSecret(for: Self.bridgeTokenKeychainKey)
        isPaired = false
        isConnected = false
        statusMessage = "Rozłączono mostek PC"
    }

    func syncAll() async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else {
            isPaired = false
            isConnected = false
            return
        }
        isPaired = true
        isSyncing = true
        defer { isSyncing = false }

        do {
            let boot = try await client.bootstrap(baseURL: hostURLString, token: token)
            hostName = boot.hostName
            if let oauthList = boot.oauthSessions, !oauthList.isEmpty {
                await OAuthSessionService.shared.saveSyncedSessions(oauthList)
                syncedOAuthBadges = await OAuthSessionService.shared.availableAccountBadges()
            }
            if !boot.accounts.isEmpty {
                accounts = boot.accounts
                if !accounts.contains(where: { $0.providerInstanceId == selectedAccount.providerInstanceId }) {
                    selectedAccount = accounts.first ?? selectedAccount
                }
            }
            if !boot.models.isEmpty {
                rosterModels = boot.models
            }
            projects = boot.projects
            if selectedProjectId == nil {
                selectedProjectId = projects.first?.id
            }

            detectCompletedThinkingRuns(previous: threads, updated: boot.threads)
            threads = boot.threads
            isConnected = true
            lastError = nil
            statusMessage = "Zsynchronizowano z \(boot.hostName) • \(threads.count) wątków"

            if let activeTid = selectedThreadId {
                selectedThreadMessages = (try? await client.fetchMessages(baseURL: hostURLString, token: token, threadId: activeTid)) ?? selectedThreadMessages
            }
            if usageData == nil {
                await refreshUsage(range: .days7, providerFilter: "all")
            }
            if let pid = selectedProjectId {
                await loadRemoteDiff(projectId: pid)
                if remoteFiles.isEmpty {
                    await loadRemoteFiles(projectId: pid, subPath: remoteCurrentPath)
                }
            }
        } catch {
            isConnected = false
            lastError = error.localizedDescription
            statusMessage = "Offline względem \(hostName)"
        }
    }

    private func detectCompletedThinkingRuns(previous: [T3SyncedThread], updated: [T3SyncedThread]) {
        let nowRunning = Set(updated.filter(\.isRunning).map(\.id))
        let finishedIDs = previouslyRunningThreadIDs.subtracting(nowRunning)
        for fid in finishedIDs {
            if let t = updated.first(where: { $0.id == fid }),
               let level = ThinkingLevel(rawValue: t.thinkingLevel),
               (level == .high || level == .extra) {
                LocalNotificationService.shared.notifyThinkingRunCompleted(
                    title: t.title,
                    modelName: t.modelId,
                    thinkingLevel: level
                )
            }
        }
        previouslyRunningThreadIDs = nowRunning
    }

    private func startPollingLoop() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, let self else { break }
                if self.isPaired {
                    await self.refreshThreadsOnly()
                }
            }
        }
    }

    private func refreshThreadsOnly() async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            let updated = try await client.fetchThreads(baseURL: hostURLString, token: token)
            detectCompletedThinkingRuns(previous: threads, updated: updated)
            threads = updated
            isConnected = true
            if let tid = selectedThreadId {
                selectedThreadMessages = try await client.fetchMessages(baseURL: hostURLString, token: token, threadId: tid)
            }
        } catch {
            isConnected = false
        }
    }

    func selectThread(_ thread: T3SyncedThread) async {
        selectedThreadId = thread.id
        selectedModelID = thread.modelId
        let savedLevel = savedThinkingLevel(for: thread.id) ?? ThinkingLevel(rawValue: thread.thinkingLevel) ?? .high
        selectedThinkingLevel = savedLevel
        if let acc = accounts.first(where: { $0.providerInstanceId == thread.providerInstanceId }) {
            selectedAccount = acc
        }
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        selectedThreadMessages = (try? await client.fetchMessages(baseURL: hostURLString, token: token, threadId: thread.id)) ?? []
    }

    func switchAccount(_ account: T3AccountSession) async {
        selectedAccount = account
        if let matchingModel = rosterModels.first(where: { $0.driverKind == account.driverKind && isFavorite($0.id) })
            ?? rosterModels.first(where: { $0.driverKind == account.driverKind }) {
            if !rosterModels.contains(where: { $0.id == selectedModelID && $0.driverKind == account.driverKind }) {
                selectedModelID = matchingModel.id
            }
        }
        await pushModelConfigurationToActiveThread()
    }

    func selectModel(_ model: T3RosterModel, thinking: ThinkingLevel) async {
        selectedModelID = model.id
        selectedThinkingLevel = thinking
        if let tid = selectedThreadId {
            saveThinkingLevel(thinking, for: tid)
        }
        if selectedAccount.driverKind != model.driverKind,
           let matchingAcc = accounts.first(where: { $0.driverKind == model.driverKind && $0.isActive }) {
            selectedAccount = matchingAcc
        }
        await pushModelConfigurationToActiveThread()
    }

    func setThinkingLevel(_ level: ThinkingLevel) async {
        selectedThinkingLevel = level
        if let tid = selectedThreadId {
            saveThinkingLevel(level, for: tid)
        }
        await pushModelConfigurationToActiveThread()
    }

    private func pushModelConfigurationToActiveThread() async {
        guard let tid = selectedThreadId,
              let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey),
              !token.isEmpty else { return }
        do {
            try await client.configureThread(
                baseURL: hostURLString,
                token: token,
                threadId: tid,
                account: selectedAccount,
                modelId: selectedModelID,
                thinkingLevel: selectedThinkingLevel
            )
            statusMessage = "Zaktualizowano wątek: \(selectedAccount.badge) • \(selectedModelID) (\(selectedThinkingLevel.rawValue))"
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func sendMessageToActiveThread(_ message: String) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let tid = selectedThreadId else { return false }
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else {
            return false
        }
        do {
            try await client.sendMessage(baseURL: hostURLString, token: token, threadId: tid, message: trimmed)
            selectedThreadMessages = try await client.fetchMessages(baseURL: hostURLString, token: token, threadId: tid)
            await refreshThreadsOnly()
            return true
        } catch {
            isConnected = false
            lastError = error.localizedDescription
            return false
        }
    }

    func organizeThread(_ threadId: String, action: String) async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            try await client.organizeThread(baseURL: hostURLString, token: token, threadId: threadId, action: action)
            await refreshThreadsOnly()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func loadRemoteFiles(projectId: String, subPath: String) async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            let resp = try await client.fetchProjectFiles(baseURL: hostURLString, token: token, projectId: projectId, subPath: subPath)
            selectedProjectId = projectId
            remoteCurrentPath = resp.currentPath ?? subPath
            remoteFiles = resp.files
        } catch {
            lastError = error.localizedDescription
        }
    }

    func openRemoteFile(projectId: String, entry: T3RemoteFileEntry) async {
        if entry.isDirectory {
            await loadRemoteFiles(projectId: projectId, subPath: entry.relativePath)
            return
        }
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            let content = try await client.fetchRemoteFileContent(baseURL: hostURLString, token: token, projectId: projectId, relativePath: entry.relativePath)
            remotePreviewFilename = entry.relativePath
            remotePreviewContent = content
        } catch {
            lastError = error.localizedDescription
        }
    }

    func loadRemoteDiff(projectId: String) async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            let resp = try await client.fetchProjectGitDiff(baseURL: hostURLString, token: token, projectId: projectId)
            remoteDiff = resp.diff
            remoteChangedFiles = resp.changedFiles
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshUsage(range: UsageTimeRange, providerFilter: String) async {
        guard let token = await KeychainStore.shared.loadSecret(for: Self.bridgeTokenKeychainKey), !token.isEmpty else { return }
        do {
            let fresh = try await client.fetchUsage(baseURL: hostURLString, token: token, days: range.dayCount, provider: providerFilter)
            usageData = fresh
            TokenUsageStore.shared.updatePCSnapshot(fresh)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func isFavorite(_ modelId: String) -> Bool {
        favoriteModelIDs.contains(modelId)
    }

    func toggleFavorite(_ modelId: String) {
        if favoriteModelIDs.contains(modelId) {
            favoriteModelIDs.remove(modelId)
        } else {
            favoriteModelIDs.insert(modelId)
        }
        UserDefaults.standard.set(Array(favoriteModelIDs), forKey: Self.favoritesDefaultsKey)
    }

    private func savedThinkingLevel(for threadId: String) -> ThinkingLevel? {
        let map = UserDefaults.standard.dictionary(forKey: Self.threadThinkingDefaultsKey) as? [String: String] ?? [:]
        guard let raw = map[threadId] else { return nil }
        return ThinkingLevel(rawValue: raw)
    }

    private func saveThinkingLevel(_ level: ThinkingLevel, for threadId: String) {
        var map = UserDefaults.standard.dictionary(forKey: Self.threadThinkingDefaultsKey) as? [String: String] ?? [:]
        map[threadId] = level.rawValue
        UserDefaults.standard.set(map, forKey: Self.threadThinkingDefaultsKey)
    }
}
