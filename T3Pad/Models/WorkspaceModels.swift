import Foundation

enum MemoryGuard {
    /// Maksymalny rozmiar pliku dopuszczony do pełnego wczytania na iPadzie 11 (A16 + 6 GB RAM).
    static let maxTextFileBytes: Int = 500 * 1024
    /// Maksymalny pojedynczy wycinek czytany przez agenta AI (64 KB).
    static let maxAgentReadSliceBytes: Int = 64 * 1024
    /// Maksymalna liczba linii zwracana w jednym wywołaniu `read_file`.
    static let maxAgentReadLines: Int = 250

    static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "ico",
        "mp4", "mov", "m4v", "mp3", "wav", "m4a", "aac",
        "wasm", "zip", "tar", "gz", "ipa", "apk", "exe", "dll", "so", "dylib",
        "pdf", "ttf", "otf", "woff", "woff2", "sqlite", "db", "bin"
    ]

    static func isBinaryExtension(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return binaryExtensions.contains(ext)
    }

    static func isLikelyBinaryData(_ data: Data) -> Bool {
        let sample = data.prefix(4096)
        return sample.contains(0)
    }
}

enum AIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case gemini = "gemini"
    case openai = "openai"
    case anthropic = "anthropic"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic Claude"
        }
    }

    var defaultModel: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .openai: return "gpt-4.1"
        case .anthropic: return "claude-sonnet-4-20250514"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .gemini: return ["gemini-2.5-flash", "gemini-2.5-pro"]
        case .openai: return ["gpt-4.1", "gpt-4.1-mini", "o4-mini"]
        case .anthropic: return ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest"]
        }
    }

    var keychainKey: String {
        switch self {
        case .gemini: return "t3pad.key.gemini"
        case .openai: return "t3pad.key.openai"
        case .anthropic: return "t3pad.key.anthropic"
        }
    }
}

enum WorkspaceTab: String, CaseIterable, Identifiable, Sendable {
    case codeAndAI = "Kod & AI"
    case diff = "Diff"
    case livePreview = "Podgląd Live"
    case cloudBrowser = "Cloud Browser"
    case mediaStudio = "Media & Wideo"
    case downloads = "Pobieranie"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .codeAndAI: return "chevron.left.forwardslash.chevron.right"
        case .diff: return "arrow.left.arrow.right.square"
        case .livePreview: return "play.display"
        case .cloudBrowser: return "cloud.fill"
        case .mediaStudio: return "film.stack"
        case .downloads: return "arrow.down.circle"
        }
    }
}

struct WorkspaceProject: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var folderName: String
    var githubOwner: String?
    var githubRepo: String?
    var githubBranch: String
    var createdAt: Date
    var lastOpenedAt: Date

    var githubFullName: String? {
        guard let owner = githubOwner, !owner.isEmpty,
              let repo = githubRepo, !repo.isEmpty else { return nil }
        return "\(owner)/\(repo)"
    }
}

struct WorkspaceFileNode: Identifiable, Hashable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let isBinary: Bool
    let modifiedAt: Date
}

enum AgentTaskStatus: String, CaseIterable, Codable, Sendable {
    case queued
    case inProgress
    case diffReady
    case completed
    case failed

    var polishTitle: String {
        switch self {
        case .queued: return "W kolejce"
        case .inProgress: return "W trakcie"
        case .diffReady: return "Gotowy diff"
        case .completed: return "Zakończone"
        case .failed: return "Błąd"
        }
    }

    var systemImage: String {
        switch self {
        case .queued: return "clock"
        case .inProgress: return "sparkles"
        case .diffReady: return "doc.text.magnifyingglass"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}

struct ToolCallRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let toolName: String
    let argumentsSummary: String
    let resultSummary: String
    let succeeded: Bool
    let timestamp: Date
}

struct FileDiff: Identifiable, Codable, Hashable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let unifiedDiff: String
    let additions: Int
    let deletions: Int
    let isNewFile: Bool
    let isDeletedFile: Bool
}

struct AgentTaskItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var prompt: String
    var provider: AIProvider
    var model: String
    var status: AgentTaskStatus
    var createdAt: Date
    var updatedAt: Date
    var summary: String
    var touchedFiles: [String]
    var diffs: [FileDiff]
    var toolCalls: [ToolCallRecord]
}

struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
        case tool
        case system
    }

    let id: UUID
    let role: Role
    let content: String
    let timestamp: Date
    let toolName: String?
}

struct GitHubRepository: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let fullName: String
    let defaultBranch: String
    let isPrivate: Bool
    let htmlURL: String
    let description: String?
    let ownerLogin: String
}

struct WorkflowDispatchInfo: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let path: String
    let state: String
}

struct WorkflowRunInfo: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
    let htmlURL: String
    let createdAt: String
}

struct PreviewConsoleEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let level: String
    let message: String
    let timestamp: Date
}

struct MediaAssetItem: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case image
        case video
    }

    let id: UUID
    let relativePath: String
    let fileURL: URL
    let kind: Kind
    let displayName: String
}

struct MediaStoryboardPlan: Codable, Hashable, Sendable {
    struct ClipStep: Codable, Hashable, Sendable, Identifiable {
        var id: String { "\(assetName)-\(durationSeconds)" }
        let assetName: String
        let durationSeconds: Double
        let caption: String
        let transition: String
    }

    let title: String
    let aspectRatio: String
    let steps: [ClipStep]
    let summary: String
}

struct BackgroundDownloadItem: Identifiable, Hashable, Sendable {
    enum State: String, Sendable {
        case queued = "W kolejce"
        case downloading = "Pobieranie"
        case completed = "Zapisano"
        case failed = "Błąd"
    }

    let id: UUID
    let sourceURL: URL
    let destinationRelativePath: String
    var progress: Double
    var bytesWritten: Int64
    var totalBytes: Int64
    var state: State
    var errorMessage: String?
}
