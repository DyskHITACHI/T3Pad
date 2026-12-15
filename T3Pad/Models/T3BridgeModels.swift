import Foundation
import SwiftUI

enum T3Theme {
    static let background = Color(red: 0.086, green: 0.078, blue: 0.122)      // #16141F
    static let elevatedCard = Color(red: 0.118, green: 0.106, blue: 0.161)    // #1E1B29
    static let subtleSurface = Color(red: 0.153, green: 0.137, blue: 0.212)   // #272336
    static let border = Color(red: 0.243, green: 0.220, blue: 0.333)          // #3E3855
    static let accentPurple = Color(red: 0.490, green: 0.420, blue: 0.960)    // #7D6BF5
    static let accentBlue = Color(red: 0.231, green: 0.510, blue: 0.965)      // #3B82F6
    static let accentTeal = Color(red: 0.078, green: 0.722, blue: 0.651)      // #14B8A6
    static let accentAmber = Color(red: 0.961, green: 0.620, blue: 0.043)     // #F59E0B
    static let textPrimary = Color(red: 0.945, green: 0.941, blue: 0.969)
    static let textSecondary = Color(red: 0.635, green: 0.612, blue: 0.729)
}

enum ThinkingLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"
    case extra = "Extra"

    var id: String { rawValue }

    var backendOptionValue: String {
        switch self {
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .extra: return "xhigh"
        }
    }

    var shortLabel: String { rawValue }

    func providerOptions(for driverKind: String) -> [String: String] {
        switch driverKind {
        case "codex":
            return ["reasoningEffort": backendOptionValue]
        case "claudeAgent":
            return ["effort": backendOptionValue]
        default:
            return ["thought_level": backendOptionValue]
        }
    }
}

struct T3AccountSession: Identifiable, Codable, Hashable, Sendable {
    let badge: String               // CO, C2, Claude, AN, A2, A3
    let providerInstanceId: String  // codex, codex_2, claudeAgent, antigravity, antigravity_2, antigravity_3
    let driverKind: String          // codex, claudeAgent, antigravity
    let displayName: String
    let accentHex: String
    var isActive: Bool
    var hasLocalSession: Bool

    var id: String { providerInstanceId }

    var accentColor: Color {
        switch badge {
        case "AN": return Color(red: 0.231, green: 0.510, blue: 0.965)
        case "A2": return Color(red: 0.545, green: 0.361, blue: 0.965)
        case "A3": return Color(red: 0.925, green: 0.286, blue: 0.600)
        case "CO": return Color(red: 0.063, green: 0.725, blue: 0.506)
        case "C2": return Color(red: 0.078, green: 0.722, blue: 0.651)
        default: return Color(red: 0.961, green: 0.620, blue: 0.043)
        }
    }

    static let defaultRoster: [T3AccountSession] = [
        T3AccountSession(badge: "AN", providerInstanceId: "antigravity", driverKind: "antigravity", displayName: "Antigravity #1", accentHex: "#3B82F6", isActive: true, hasLocalSession: true),
        T3AccountSession(badge: "A2", providerInstanceId: "antigravity_2", driverKind: "antigravity", displayName: "Antigravity #2", accentHex: "#8B5CF6", isActive: true, hasLocalSession: true),
        T3AccountSession(badge: "A3", providerInstanceId: "antigravity_3", driverKind: "antigravity", displayName: "Antigravity #3", accentHex: "#EC4899", isActive: true, hasLocalSession: true),
        T3AccountSession(badge: "CO", providerInstanceId: "codex", driverKind: "codex", displayName: "Codex #1", accentHex: "#10B981", isActive: true, hasLocalSession: true),
        T3AccountSession(badge: "C2", providerInstanceId: "codex_2", driverKind: "codex", displayName: "Codex #2", accentHex: "#14B8A6", isActive: true, hasLocalSession: true),
        T3AccountSession(badge: "Claude", providerInstanceId: "claudeAgent", driverKind: "claudeAgent", displayName: "Claude", accentHex: "#F59E0B", isActive: true, hasLocalSession: true)
    ]
}

struct T3RosterModel: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let driverKind: String
    let providerInstanceId: String
    let thinkingLevels: [String]
    var isFavorite: Bool

    static let fallbackRoster: [T3RosterModel] = [
        T3RosterModel(id: "gemini-4-hydrogen", name: "Gemini 4 Hydrogen", driverKind: "antigravity", providerInstanceId: "antigravity_2", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: true),
        T3RosterModel(id: "gemini-4-neon", name: "Gemini 4 Neon", driverKind: "antigravity", providerInstanceId: "antigravity_2", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: true),
        T3RosterModel(id: "gemini-4-carbon", name: "Gemini 4 Carbon", driverKind: "antigravity", providerInstanceId: "antigravity_2", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "gemini-4-argon", name: "Gemini 4 Argon", driverKind: "antigravity", providerInstanceId: "antigravity_2", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", driverKind: "antigravity", providerInstanceId: "antigravity_2", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "gpt-6-luna", name: "GPT-6 Luna", driverKind: "codex", providerInstanceId: "codex", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: true),
        T3RosterModel(id: "gpt-6.3-astra", name: "GPT-6.3 Astra", driverKind: "codex", providerInstanceId: "codex", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "gpt-6.1-sol", name: "GPT-6.1 Sol", driverKind: "codex", providerInstanceId: "codex", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "claude-opus-5-5", name: "Claude Opus 5.5", driverKind: "claudeAgent", providerInstanceId: "claudeAgent", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: true),
        T3RosterModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", driverKind: "claudeAgent", providerInstanceId: "claudeAgent", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "claude-fable-5-2", name: "Claude Fable 5.2", driverKind: "claudeAgent", providerInstanceId: "claudeAgent", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false),
        T3RosterModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", driverKind: "claudeAgent", providerInstanceId: "claudeAgent", thinkingLevels: ["Low", "Medium", "High", "Extra"], isFavorite: false)
    ]
}

struct T3SyncedProject: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let workspaceRoot: String
    let hostName: String
    let updatedAt: String?
    let isPinned: Bool
}

struct T3SyncedThread: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let projectId: String?
    let title: String
    var status: String
    var isPinned: Bool
    var isSettled: Bool
    var providerInstanceId: String
    var accountBadge: String
    var modelId: String
    var thinkingLevel: String
    let createdAt: String?
    let updatedAt: String?

    var isRunning: Bool {
        let lower = status.lowercased()
        return lower == "running" || lower == "starting" || lower == "preparing" || lower == "queued"
    }

    var relativeTimeLabel: String {
        guard let updatedAt, let date = Self.parseISO(updatedAt) else { return "teraz" }
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }

    private static func parseISO(_ value: String) -> Date? {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fmt.date(from: value) { return d }
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.date(from: value)
    }
}

struct T3SyncedMessage: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let role: String
    let content: String
    let timestamp: String?
}

struct T3RemoteFileEntry: Identifiable, Codable, Hashable, Sendable {
    let name: String
    let relativePath: String
    let isDirectory: Bool
    let sizeBytes: Int

    var id: String { relativePath }
}

struct OAuthTokenCredential: Identifiable, Codable, Hashable, Sendable {
    let providerInstanceId: String
    let accountBadge: String
    let driverKind: String
    let email: String
    var accessToken: String
    var refreshToken: String
    var expiresAt: String
    var accountId: String
    var projectId: String?
    var tokenEndpoint: String
    var clientId: String
    var clientSecret: String

    var id: String { providerInstanceId }

    var aiProvider: AIProvider {
        switch driverKind {
        case "codex": return .openai
        case "claudeAgent": return .anthropic
        default: return .gemini
        }
    }
}

enum ProjectTemplate: String, CaseIterable, Identifiable, Sendable {
    case empty = "Pusty projekt"
    case webHTML = "Strona WWW (HTML/CSS/JS)"
    case swift = "Swift"
    case python = "Python"
    case markdown = "Markdown"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .empty: return "folder"
        case .webHTML: return "safari"
        case .swift: return "swift"
        case .python: return "terminal"
        case .markdown: return "doc.richtext"
        }
    }
}

enum WorkspaceLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case chatOnly = "Tylko Czat (100%)"
    case splitTwo = "Dzielony (2 panele)"
    case fullThree = "Pełny Workspace (3 panele)"

    var id: String { rawValue }

    var panelCount: Int {
        switch self {
        case .chatOnly: return 1
        case .splitTwo: return 2
        case .fullThree: return 3
        }
    }

    var nextMode: WorkspaceLayoutMode {
        switch self {
        case .chatOnly: return .splitTwo
        case .splitTwo: return .fullThree
        case .fullThree: return .chatOnly
        }
    }

    var systemImage: String {
        switch self {
        case .chatOnly: return "rectangle"
        case .splitTwo: return "rectangle.split.2x1"
        case .fullThree: return "rectangle.split.3x1"
        }
    }
}

struct BridgeBootstrapResponse: Codable, Sendable {
    let hostName: String
    let accounts: [T3AccountSession]
    let oauthSessions: [OAuthTokenCredential]?
    let models: [T3RosterModel]
    let projects: [T3SyncedProject]
    let threads: [T3SyncedThread]
}

struct BridgePairResponse: Codable, Sendable {
    let token: String
    let hostName: String
    let bridgeVersion: String
}

struct BridgeThreadListResponse: Codable, Sendable {
    let threads: [T3SyncedThread]
}

struct BridgeThreadMessagesResponse: Codable, Sendable {
    let threadId: String
    let messages: [T3SyncedMessage]
}

struct BridgeProjectFilesResponse: Codable, Sendable {
    let projectId: String
    let root: String
    let currentPath: String?
    let files: [T3RemoteFileEntry]
}

struct BridgeRemoteFileContentResponse: Codable, Sendable {
    let path: String
    let content: String
}

struct BridgeGitDiffResponse: Codable, Sendable {
    let projectId: String
    let diff: String
    let changedFiles: [String]
}

// MARK: - Usage Dashboard Analytics

enum UsageTimeRange: String, CaseIterable, Identifiable, Sendable {
    case past24h = "Past 24h"
    case days7 = "7 days"
    case days30 = "30 days"
    case days90 = "90 days"

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .past24h: return 1
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        }
    }
}

enum UsageMetricMode: String, CaseIterable, Identifiable, Sendable {
    case cost = "Cost"
    case tokens = "Tokens"
    case limits = "Limits"

    var id: String { rawValue }
}

enum UsageBreakdownTab: String, CaseIterable, Identifiable, Sendable {
    case model = "Model"
    case day = "Day"

    var id: String { rawValue }
}

struct UsageProviderRow: Identifiable, Codable, Sendable {
    let provider: String
    let sessions: Int
    let costUsd: Double
    let tokens: Int
    let sharePercent: Double

    var id: String { provider }
}

struct UsageDailyPoint: Identifiable, Codable, Sendable {
    let day: String
    let tokens: Int
    let costUsd: Double
    let cachedTokens: Int
    let outputTokens: Int

    var id: String { day }
}

struct UsageTotals: Codable, Sendable {
    let processedTokens: Int
    let cachedInputTokens: Int
    let uncachedInputTokens: Int
    let outputTokens: Int
    let cacheSavingsUsd: Double
}

struct UsageCategoryCost: Codable, Sendable {
    let input: Double
    let cacheRead: Double
    let output: Double
}

struct UsageBreakdownRow: Identifiable, Codable, Sendable {
    let rank: Int
    let model: String
    let provider: String
    let costUsd: Double
    let sharePercent: Double
    let tokens: Int

    var id: String { "\(rank)-\(provider)-\(model)" }
}

struct UsageAccountLimitRow: Identifiable, Codable, Sendable {
    let accountBadge: String
    let providerInstanceId: String
    let displayName: String
    let status: String
    let sessionSharePercent: Double

    var id: String { providerInstanceId }
}

struct UsageAnalyticsData: Codable, Sendable {
    let environment: String
    let days: Int
    let providerFilter: String
    let headlineCostUsd: Double
    let headlineTotalTokens: Int
    let sessionCount: Int
    let providers: [UsageProviderRow]
    let dailySeries: [UsageDailyPoint]
    let totals: UsageTotals
    let categoryCostUsd: UsageCategoryCost
    let breakdownByModel: [UsageBreakdownRow]
    let breakdownByDay: [UsageBreakdownRow]
    let limits: [UsageAccountLimitRow]?
}
