import Foundation
import Observation

enum UsageEnvironmentScope: String, CaseIterable, Identifiable, Sendable {
    case pcT3Code = "PC (t3code)"
    case ipadDirect = "Tylko iPad (iPad Direct)"
    case combinedAndLimits = "Łącznie + Limity"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .pcT3Code: return "desktopcomputer"
        case .ipadDirect: return "ipad"
        case .combinedAndLimits: return "square.stack.3d.up.fill"
        }
    }
}

struct LocalTokenUsageEvent: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    let timestamp: Date
    let day: String
    let provider: String // "antigravity", "codex", "claudeAgent", etc.
    let accountBadge: String
    let model: String
    let uncachedInputTokens: Int
    let cachedInputTokens: Int
    let outputTokens: Int
    let costUsd: Double
    let cacheSavingsUsd: Double
    let sessionID: UUID
}

struct CloudUsageSyncBundle: Codable, Sendable {
    var updatedAt: Date
    var pcHostName: String
    var pcSnapshot: UsageAnalyticsData?
    var ipadSnapshotUpdatedAt: Date?
    var ipadTotalsSummary: UsageTotals?
}

@Observable
@MainActor
final class TokenUsageStore {
    static let shared = TokenUsageStore()

    static let cloudGistFilename = "t3pad-usage-sync.json"
    private static let gistIDDefaultsKey = "t3pad.usage.cloudGistID"
    private static let iCloudKVSKey = "t3pad.usage.cloudBundle.v1"

    private(set) var localEvents: [LocalTokenUsageEvent] = []
    private(set) var cachedPCSnapshot: UsageAnalyticsData?
    private(set) var cachedPCSyncedAt: Date?
    private(set) var lastCloudSyncMessage: String = "Cache lokalny"
    private(set) var isSyncing: Bool = false
    private(set) var refreshedOAuthStatus: [String: String] = [:] // badge -> status

    private var uploadDebounceTask: Task<Void, Never>?

    private init() {
        loadFromDiskAndICloud()
    }

    private var storageDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("T3PadUsage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var localEventsURL: URL { storageDirectory.appendingPathComponent("ipad_usage_events.json") }
    private var pcSnapshotURL: URL { storageDirectory.appendingPathComponent("pc_usage_snapshot.json") }

    // MARK: - Recording & Persistence

    func recordLocalUsage(
        driverKind: String,
        accountBadge: String,
        model: String,
        usage: LLMTokenUsage,
        sessionID: UUID
    ) {
        let normalizedProvider = Self.normalizeProvider(driverKind: driverKind)
        let rates = Self.ratesPerMillion(provider: normalizedProvider)
        let inputCost = (Double(usage.uncachedInputTokens) / 1_000_000.0) * rates.uncachedInput
        let cacheReadCost = (Double(usage.cachedInputTokens) / 1_000_000.0) * rates.cachedInput
        let outputCost = (Double(usage.outputTokens) / 1_000_000.0) * rates.output
        let totalCost = inputCost + cacheReadCost + outputCost
        let savings = max(0, (Double(usage.cachedInputTokens) / 1_000_000.0) * (rates.uncachedInput - rates.cachedInput))

        let now = Date()
        let event = LocalTokenUsageEvent(
            id: UUID(),
            timestamp: now,
            day: Self.dayString(from: now),
            provider: normalizedProvider,
            accountBadge: accountBadge,
            model: model,
            uncachedInputTokens: usage.uncachedInputTokens,
            cachedInputTokens: usage.cachedInputTokens,
            outputTokens: usage.outputTokens,
            costUsd: totalCost,
            cacheSavingsUsd: savings,
            sessionID: sessionID
        )
        localEvents.append(event)
        if localEvents.count > 4000 {
            localEvents = Array(localEvents.suffix(3500))
        }
        saveLocalEventsToDisk()
        scheduleCloudUpload()
    }

    func updatePCSnapshot(_ snapshot: UsageAnalyticsData) {
        cachedPCSnapshot = snapshot
        cachedPCSyncedAt = Date()
        savePCSnapshotToDisk()
        pushBundleToICloud()
        scheduleCloudUpload()
    }

    // MARK: - Full Refresh (LAN/Tailscale + Cloud Gist + iCloud + OAuth Quota Check)

    func refreshAll(bridge: T3BridgeSyncService, range: UsageTimeRange, providerFilter: String) async {
        isSyncing = true
        defer { isSyncing = false }

        // 1. Odśwież status kont OAuth lokalnie na iPadzie (AN, A2, A3, CO, C2, Claude)
        await refreshAccountQuotaStates(accounts: bridge.accounts)

        // 2. Jeśli mostek PC jest osiągalny po LAN / Tailscale, pobierz najświeższy snapshot z PC
        if bridge.isPaired {
            await bridge.refreshUsage(range: range, providerFilter: providerFilter)
            if let livePC = bridge.usageData, bridge.isConnected {
                cachedPCSnapshot = livePC
                cachedPCSyncedAt = Date()
                savePCSnapshotToDisk()
                pushBundleToICloud()
                await uploadCloudBundleToGistIfAvailable()
                lastCloudSyncMessage = "Live PC (\(livePC.environment)) + Gist Sync"
                return
            }
        }

        // 3. Gdy PC jest wyłączony lub jesteśmy poza domem: pobierz ostatni snapshot PC z prywatnego GitHub Gist lub iCloud
        if await pullCloudBundleFromGistIfAvailable() {
            lastCloudSyncMessage = "Chmura Gist (PC offline)"
        } else {
            pullBundleFromICloud()
            if cachedPCSnapshot != nil {
                lastCloudSyncMessage = "iCloud / Cache offline"
            } else {
                lastCloudSyncMessage = "Brak snapshotu PC (dodaj GitHub PAT lub sparuj PC)"
            }
        }
    }

    private func refreshAccountQuotaStates(accounts: [T3AccountSession]) async {
        var nextStatus: [String: String] = [:]
        for acc in accounts {
            if let cred = await OAuthSessionService.shared.validCredential(for: acc.providerInstanceId) {
                nextStatus[acc.badge] = cred.accessToken.isEmpty ? "Standby" : "OAuth Aktywny"
            } else if acc.isActive {
                nextStatus[acc.badge] = "PC Bridge / BYOK"
            } else {
                nextStatus[acc.badge] = "Wyłączone"
            }
        }
        refreshedOAuthStatus = nextStatus
    }

    // MARK: - Analytics Aggregation Across 3 Environments

    func analytics(
        for scope: UsageEnvironmentScope,
        range: UsageTimeRange,
        providerFilter: String,
        accounts: [T3AccountSession],
        pcFallbackHostName: String
    ) -> UsageAnalyticsData {
        let localData = buildLocalAnalytics(range: range, providerFilter: providerFilter, accounts: accounts)
        let pcData = cachedPCSnapshot ?? Self.emptyPCAnalytics(hostName: pcFallbackHostName, days: range.dayCount, providerFilter: providerFilter, accounts: accounts)

        switch scope {
        case .pcT3Code:
            return applyProviderFilter(pcData, providerFilter: providerFilter, accounts: accounts)
        case .ipadDirect:
            return localData
        case .combinedAndLimits:
            return mergeAnalytics(pc: applyProviderFilter(pcData, providerFilter: providerFilter, accounts: accounts), ipad: localData, accounts: accounts)
        }
    }

    private func buildLocalAnalytics(
        range: UsageTimeRange,
        providerFilter: String,
        accounts: [T3AccountSession]
    ) -> UsageAnalyticsData {
        let cutoffDate = Calendar.current.date(byAdding: .day, value: -max(1, range.dayCount), to: Date()) ?? Date()
        let filtered = localEvents.filter { event in
            guard event.timestamp >= cutoffDate else { return false }
            if providerFilter != "all" {
                return event.provider.lowercased() == providerFilter.lowercased()
            }
            return true
        }

        var uncachedTotal = 0
        var cachedTotal = 0
        var outputTotal = 0
        var costTotal = 0.0
        var savingsTotal = 0.0
        var catInput = 0.0
        var catCache = 0.0
        var catOutput = 0.0

        var sessionsByProvider: [String: Set<UUID>] = [:]
        var costByProvider: [String: Double] = [:]
        var tokensByProvider: [String: Int] = [:]

        var dailyMap: [String: (tokens: Int, cost: Double, cached: Int, output: Int)] = [:]
        var modelMap: [String: (model: String, provider: String, cost: Double, tokens: Int)] = [:]
        var allSessions = Set<UUID>()

        for ev in filtered {
            allSessions.insert(ev.sessionID)
            let tokens = ev.uncachedInputTokens + ev.cachedInputTokens + ev.outputTokens
            uncachedTotal += ev.uncachedInputTokens
            cachedTotal += ev.cachedInputTokens
            outputTotal += ev.outputTokens
            costTotal += ev.costUsd
            savingsTotal += ev.cacheSavingsUsd

            let rates = Self.ratesPerMillion(provider: ev.provider)
            catInput += (Double(ev.uncachedInputTokens) / 1_000_000.0) * rates.uncachedInput
            catCache += (Double(ev.cachedInputTokens) / 1_000_000.0) * rates.cachedInput
            catOutput += (Double(ev.outputTokens) / 1_000_000.0) * rates.output

            sessionsByProvider[ev.provider, default: []].insert(ev.sessionID)
            costByProvider[ev.provider, default: 0] += ev.costUsd
            tokensByProvider[ev.provider, default: 0] += tokens

            var d = dailyMap[ev.day] ?? (0, 0, 0, 0)
            d.tokens += tokens
            d.cost += ev.costUsd
            d.cached += ev.cachedInputTokens
            d.output += ev.outputTokens
            dailyMap[ev.day] = d

            let mKey = "\(ev.provider)::\(ev.model)"
            var m = modelMap[mKey] ?? (ev.model, ev.provider, 0, 0)
            m.cost += ev.costUsd
            m.tokens += tokens
            modelMap[mKey] = m
        }

        let processedTotal = uncachedTotal + cachedTotal + outputTotal
        let denom = costTotal > 0 ? costTotal : max(1.0, Double(processedTotal))
        let useTokensForShare = costTotal <= 0

        let providerRows = costByProvider.keys.map { prov -> UsageProviderRow in
            let pCost = costByProvider[prov] ?? 0
            let pTok = tokensByProvider[prov] ?? 0
            let numerator = useTokensForShare ? Double(pTok) : pCost
            return UsageProviderRow(
                provider: prov,
                sessions: sessionsByProvider[prov]?.count ?? 0,
                costUsd: pCost,
                tokens: pTok,
                sharePercent: (numerator / denom) * 100.0
            )
        }
        .sorted { $0.tokens > $1.tokens }

        let dailySeries = dailyMap.keys.sorted().map { day -> UsageDailyPoint in
            let entry = dailyMap[day]!
            return UsageDailyPoint(
                day: day,
                tokens: entry.tokens,
                costUsd: entry.cost,
                cachedTokens: entry.cached,
                outputTokens: entry.output
            )
        }

        let breakdownByModel = modelMap.values
            .sorted { $0.tokens > $1.tokens }
            .enumerated()
            .map { idx, item in
                let numerator = useTokensForShare ? Double(item.tokens) : item.cost
                return UsageBreakdownRow(
                    rank: idx + 1,
                    model: item.model,
                    provider: item.provider,
                    costUsd: item.cost,
                    sharePercent: (numerator / denom) * 100.0,
                    tokens: item.tokens
                )
            }

        let breakdownByDay = dailySeries.reversed().enumerated().map { idx, d in
            let numerator = useTokensForShare ? Double(d.tokens) : d.costUsd
            return UsageBreakdownRow(
                rank: idx + 1,
                model: d.day,
                provider: "daily",
                costUsd: d.costUsd,
                sharePercent: (numerator / denom) * 100.0,
                tokens: d.tokens
            )
        }

        let limitRows = computeAccountLimits(accounts: accounts, events: filtered)

        return UsageAnalyticsData(
            environment: "iPad Direct",
            days: range.dayCount,
            providerFilter: providerFilter,
            headlineCostUsd: costTotal,
            headlineTotalTokens: processedTotal,
            sessionCount: allSessions.count,
            providers: providerRows,
            dailySeries: dailySeries,
            totals: UsageTotals(
                processedTokens: processedTotal,
                cachedInputTokens: cachedTotal,
                uncachedInputTokens: uncachedTotal,
                outputTokens: outputTotal,
                cacheSavingsUsd: savingsTotal
            ),
            categoryCostUsd: UsageCategoryCost(input: catInput, cacheRead: catCache, output: catOutput),
            breakdownByModel: breakdownByModel,
            breakdownByDay: breakdownByDay,
            limits: limitRows
        )
    }

    private func mergeAnalytics(pc: UsageAnalyticsData, ipad: UsageAnalyticsData, accounts: [T3AccountSession]) -> UsageAnalyticsData {
        let totalCost = pc.headlineCostUsd + ipad.headlineCostUsd
        let totalTokens = pc.headlineTotalTokens + ipad.headlineTotalTokens

        var provMerged: [String: (sessions: Int, cost: Double, tokens: Int)] = [:]
        for p in pc.providers + ipad.providers {
            let key = p.provider
            var cur = provMerged[key] ?? (0, 0, 0)
            cur.sessions += p.sessions
            cur.cost += p.costUsd
            cur.tokens += p.tokens
            provMerged[key] = cur
        }

        let denom = totalCost > 0 ? totalCost : max(1.0, Double(totalTokens))
        let useTok = totalCost <= 0
        let providers = provMerged.map { key, val in
            UsageProviderRow(
                provider: key,
                sessions: val.sessions,
                costUsd: val.cost,
                tokens: val.tokens,
                sharePercent: ((useTok ? Double(val.tokens) : val.cost) / denom) * 100.0
            )
        }
        .sorted { $0.tokens > $1.tokens }

        var dailyMap: [String: (tokens: Int, cost: Double, cached: Int, output: Int)] = [:]
        for d in pc.dailySeries + ipad.dailySeries {
            var cur = dailyMap[d.day] ?? (0, 0, 0, 0)
            cur.tokens += d.tokens
            cur.cost += d.costUsd
            cur.cached += d.cachedTokens
            cur.output += d.outputTokens
            dailyMap[d.day] = cur
        }
        let dailySeries = dailyMap.keys.sorted().map { day -> UsageDailyPoint in
            let v = dailyMap[day]!
            return UsageDailyPoint(day: day, tokens: v.tokens, costUsd: v.cost, cachedTokens: v.cached, outputTokens: v.output)
        }

        var modelMap: [String: (model: String, provider: String, cost: Double, tokens: Int)] = [:]
        for row in pc.breakdownByModel + ipad.breakdownByModel {
            let k = "\(row.provider)::\(row.model)"
            var cur = modelMap[k] ?? (row.model, row.provider, 0, 0)
            cur.cost += row.costUsd
            cur.tokens += row.tokens
            modelMap[k] = cur
        }
        let breakdownByModel = modelMap.values
            .sorted { $0.tokens > $1.tokens }
            .enumerated()
            .map { idx, item in
                UsageBreakdownRow(
                    rank: idx + 1,
                    model: item.model,
                    provider: item.provider,
                    costUsd: item.cost,
                    sharePercent: ((useTok ? Double(item.tokens) : item.cost) / denom) * 100.0,
                    tokens: item.tokens
                )
            }

        let breakdownByDay = dailySeries.reversed().enumerated().map { idx, d in
            UsageBreakdownRow(
                rank: idx + 1,
                model: d.day,
                provider: "daily",
                costUsd: d.costUsd,
                sharePercent: ((useTok ? Double(d.tokens) : d.costUsd) / denom) * 100.0,
                tokens: d.tokens
            )
        }

        let combinedLimits = mergeLimits(pcLimits: pc.limits ?? [], ipadLimits: ipad.limits ?? [], accounts: accounts)

        return UsageAnalyticsData(
            environment: "\(pc.environment) + iPad Direct",
            days: max(pc.days, ipad.days),
            providerFilter: ipad.providerFilter,
            headlineCostUsd: totalCost,
            headlineTotalTokens: totalTokens,
            sessionCount: pc.sessionCount + ipad.sessionCount,
            providers: providers,
            dailySeries: dailySeries,
            totals: UsageTotals(
                processedTokens: pc.totals.processedTokens + ipad.totals.processedTokens,
                cachedInputTokens: pc.totals.cachedInputTokens + ipad.totals.cachedInputTokens,
                uncachedInputTokens: pc.totals.uncachedInputTokens + ipad.totals.uncachedInputTokens,
                outputTokens: pc.totals.outputTokens + ipad.totals.outputTokens,
                cacheSavingsUsd: pc.totals.cacheSavingsUsd + ipad.totals.cacheSavingsUsd
            ),
            categoryCostUsd: UsageCategoryCost(
                input: pc.categoryCostUsd.input + ipad.categoryCostUsd.input,
                cacheRead: pc.categoryCostUsd.cacheRead + ipad.categoryCostUsd.cacheRead,
                output: pc.categoryCostUsd.output + ipad.categoryCostUsd.output
            ),
            breakdownByModel: breakdownByModel,
            breakdownByDay: breakdownByDay,
            limits: combinedLimits
        )
    }

    private func computeAccountLimits(accounts: [T3AccountSession], events: [LocalTokenUsageEvent]) -> [UsageAccountLimitRow] {
        let totalLocalTokens = max(1, events.reduce(0) { $0 + $1.uncachedInputTokens + $1.cachedInputTokens + $1.outputTokens })
        return accounts.map { acc in
            let accTokens = events
                .filter { $0.accountBadge.caseInsensitiveCompare(acc.badge) == .orderedSame }
                .reduce(0) { $0 + $1.uncachedInputTokens + $1.cachedInputTokens + $1.outputTokens }
            let pct = events.isEmpty ? 0.0 : min(100.0, (Double(accTokens) / Double(totalLocalTokens)) * 100.0)
            let liveStatus = refreshedOAuthStatus[acc.badge] ?? (acc.isActive ? "Aktywne" : "Standby")
            return UsageAccountLimitRow(
                accountBadge: acc.badge,
                providerInstanceId: acc.providerInstanceId,
                displayName: acc.displayName,
                status: liveStatus,
                sessionSharePercent: (pct * 10).rounded() / 10
            )
        }
    }

    private func mergeLimits(
        pcLimits: [UsageAccountLimitRow],
        ipadLimits: [UsageAccountLimitRow],
        accounts: [T3AccountSession]
    ) -> [UsageAccountLimitRow] {
        accounts.map { acc in
            let pcRow = pcLimits.first { $0.accountBadge == acc.badge }
            let ipadRow = ipadLimits.first { $0.accountBadge == acc.badge }
            let mergedShare = min(100.0, ((pcRow?.sessionSharePercent ?? 0) + (ipadRow?.sessionSharePercent ?? 0)))
            let status = refreshedOAuthStatus[acc.badge] ?? pcRow?.status ?? ipadRow?.status ?? (acc.isActive ? "Active" : "Standby")
            return UsageAccountLimitRow(
                accountBadge: acc.badge,
                providerInstanceId: acc.providerInstanceId,
                displayName: acc.displayName,
                status: status,
                sessionSharePercent: (mergedShare * 10).rounded() / 10
            )
        }
    }

    private func applyProviderFilter(
        _ data: UsageAnalyticsData,
        providerFilter: String,
        accounts: [T3AccountSession]
    ) -> UsageAnalyticsData {
        guard providerFilter != "all" else { return data }
        let matchedProviders = data.providers.filter { $0.provider.lowercased() == providerFilter.lowercased() }
        let matchedModels = data.breakdownByModel.filter { $0.provider.lowercased() == providerFilter.lowercased() }
        let sumCost = matchedProviders.reduce(0.0) { $0 + $1.costUsd }
        let sumTok = matchedProviders.reduce(0) { $0 + $1.tokens }
        let sumSess = matchedProviders.reduce(0) { $0 + $1.sessions }
        let matchedLimits = (data.limits ?? []).filter { row in
            guard let acc = accounts.first(where: { $0.providerInstanceId == row.providerInstanceId }) else { return true }
            return acc.driverKind.lowercased() == providerFilter.lowercased()
        }
        return UsageAnalyticsData(
            environment: data.environment,
            days: data.days,
            providerFilter: providerFilter,
            headlineCostUsd: sumCost,
            headlineTotalTokens: sumTok,
            sessionCount: sumSess,
            providers: matchedProviders,
            dailySeries: data.dailySeries,
            totals: data.totals,
            categoryCostUsd: data.categoryCostUsd,
            breakdownByModel: matchedModels,
            breakdownByDay: data.breakdownByDay,
            limits: matchedLimits
        )
    }

    // MARK: - Cloud Gist + iCloud Sync

    private func scheduleCloudUpload() {
        uploadDebounceTask?.cancel()
        uploadDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            await self.uploadCloudBundleToGistIfAvailable()
        }
    }

    private func makeCurrentCloudBundle() -> CloudUsageSyncBundle {
        let localSummary = buildLocalAnalytics(range: .days30, providerFilter: "all", accounts: T3AccountSession.defaultRoster).totals
        return CloudUsageSyncBundle(
            updatedAt: Date(),
            pcHostName: cachedPCSnapshot?.environment ?? "PC",
            pcSnapshot: cachedPCSnapshot,
            ipadSnapshotUpdatedAt: Date(),
            ipadTotalsSummary: localSummary
        )
    }

    private func uploadCloudBundleToGistIfAvailable() async {
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey),
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        let bundle = makeCurrentCloudBundle()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(bundle),
              let content = String(data: data, encoding: .utf8) else { return }

        let knownID = UserDefaults.standard.string(forKey: Self.gistIDDefaultsKey)
        if let newID = try? await GitHubClient.shared.upsertPrivateGist(
            filename: Self.cloudGistFilename,
            content: content,
            description: "T3Pad Private Usage Sync (PC + iPad Direct)",
            token: token,
            existingGistID: knownID
        ) {
            UserDefaults.standard.set(newID, forKey: Self.gistIDDefaultsKey)
        }
    }

    private func pullCloudBundleFromGistIfAvailable() async -> Bool {
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey),
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let knownID = UserDefaults.standard.string(forKey: Self.gistIDDefaultsKey)
        guard let res = try? await GitHubClient.shared.fetchPrivateGistContent(
            filename: Self.cloudGistFilename,
            token: token,
            knownGistID: knownID
        ), let data = res.content.data(using: .utf8) else {
            return false
        }
        UserDefaults.standard.set(res.gistID, forKey: Self.gistIDDefaultsKey)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let bundle = try? decoder.decode(CloudUsageSyncBundle.self, from: data),
              let pcSnap = bundle.pcSnapshot else {
            return false
        }
        cachedPCSnapshot = pcSnap
        cachedPCSyncedAt = bundle.updatedAt
        savePCSnapshotToDisk()
        pushBundleToICloud()
        return true
    }

    private func pushBundleToICloud() {
        let bundle = makeCurrentCloudBundle()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(bundle), data.count < 900_000 {
            NSUbiquitousKeyValueStore.default.set(data, forKey: Self.iCloudKVSKey)
            NSUbiquitousKeyValueStore.default.synchronize()
        }
    }

    private func pullBundleFromICloud() {
        NSUbiquitousKeyValueStore.default.synchronize()
        guard let data = NSUbiquitousKeyValueStore.default.data(forKey: Self.iCloudKVSKey) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let bundle = try? decoder.decode(CloudUsageSyncBundle.self, from: data),
           let remotePC = bundle.pcSnapshot {
            if cachedPCSyncedAt == nil || bundle.updatedAt > cachedPCSyncedAt! {
                cachedPCSnapshot = remotePC
                cachedPCSyncedAt = bundle.updatedAt
                savePCSnapshotToDisk()
            }
        }
    }

    // MARK: - Local Disk I/O

    private func saveLocalEventsToDisk() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(localEvents) {
            try? data.write(to: localEventsURL, options: .atomic)
        }
    }

    private func savePCSnapshotToDisk() {
        guard let cachedPCSnapshot else { return }
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(cachedPCSnapshot) {
            try? data.write(to: pcSnapshotURL, options: .atomic)
        }
    }

    private func loadFromDiskAndICloud() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: localEventsURL),
           let decoded = try? decoder.decode([LocalTokenUsageEvent].self, from: data) {
            localEvents = decoded
        }
        if let snapData = try? Data(contentsOf: pcSnapshotURL),
           let decodedSnap = try? JSONDecoder().decode(UsageAnalyticsData.self, from: snapData) {
            cachedPCSnapshot = decodedSnap
        }
        pullBundleFromICloud()
    }

    // MARK: - Helpers

    private static func normalizeProvider(driverKind: String) -> String {
        switch driverKind.lowercased() {
        case "codex", "openai": return "codex"
        case "claudeagent", "claude", "anthropic": return "claudeAgent"
        default: return "antigravity"
        }
    }

    private static func ratesPerMillion(provider: String) -> (uncachedInput: Double, cachedInput: Double, output: Double) {
        switch provider.lowercased() {
        case "codex":
            return (2.50, 0.625, 10.0)
        case "claudeagent":
            return (3.00, 0.30, 15.0)
        default:
            return (1.25, 0.31, 5.0)
        }
    }

    private static func dayString(from date: Date) -> String {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }

    private static func emptyPCAnalytics(hostName: String, days: Int, providerFilter: String, accounts: [T3AccountSession]) -> UsageAnalyticsData {
        UsageAnalyticsData(
            environment: hostName,
            days: days,
            providerFilter: providerFilter,
            headlineCostUsd: 0,
            headlineTotalTokens: 0,
            sessionCount: 0,
            providers: [],
            dailySeries: [],
            totals: UsageTotals(processedTokens: 0, cachedInputTokens: 0, uncachedInputTokens: 0, outputTokens: 0, cacheSavingsUsd: 0),
            categoryCostUsd: UsageCategoryCost(input: 0, cacheRead: 0, output: 0),
            breakdownByModel: [],
            breakdownByDay: [],
            limits: accounts.map {
                UsageAccountLimitRow(
                    accountBadge: $0.badge,
                    providerInstanceId: $0.providerInstanceId,
                    displayName: $0.displayName,
                    status: $0.isActive ? "Active" : "Standby",
                    sessionSharePercent: 0
                )
            }
        )
    }
}
