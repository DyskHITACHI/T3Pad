import Foundation

struct ActiveAgentRunCheckpoint: Codable, Sendable {
    let taskID: UUID
    let projectID: UUID
    let iteration: Int
    let turns: [LLMConversationTurn]
    let collectedDiffs: [FileDiff]
    let touchedFiles: [String]
    let updatedAt: Date
}

struct AgentOrchestratorSnapshot: Codable, Sendable {
    let tasks: [AgentTaskItem]
    let messages: [ChatMessage]
    let queuedTaskIDs: [UUID]
    let activeCheckpoint: ActiveAgentRunCheckpoint?
    let savedAt: Date
}

/// Atomic checkpoint storage under `Application Support/T3Pad/checkpoints/`
/// so agent loops survive iPadOS suspension and resume with zero lost context.
actor AgentCheckpointStore {
    static let shared = AgentCheckpointStore()

    private let checkpointsDir: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport
            .appendingPathComponent("T3Pad", isDirectory: true)
            .appendingPathComponent("checkpoints", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var snapshotURL: URL {
        checkpointsDir.appendingPathComponent("orchestrator_snapshot.json")
    }

    func saveSnapshot(_ snapshot: AgentOrchestratorSnapshot) throws {
        try FileManager.default.createDirectory(at: checkpointsDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: snapshotURL, options: .atomic)

        if let active = snapshot.activeCheckpoint {
            let taskFile = checkpointsDir.appendingPathComponent("task_\(active.taskID.uuidString).json")
            let taskData = try encoder.encode(active)
            try taskData.write(to: taskFile, options: .atomic)
        }
    }

    func loadSnapshot() -> AgentOrchestratorSnapshot? {
        guard FileManager.default.fileExists(atPath: snapshotURL.path),
              let data = try? Data(contentsOf: snapshotURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AgentOrchestratorSnapshot.self, from: data)
    }

    func clearTaskCheckpoint(taskID: UUID) {
        let taskFile = checkpointsDir.appendingPathComponent("task_\(taskID.uuidString).json")
        try? FileManager.default.removeItem(at: taskFile)
    }
}
