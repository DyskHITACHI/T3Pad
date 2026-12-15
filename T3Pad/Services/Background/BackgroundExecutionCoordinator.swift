import BackgroundTasks
import Foundation

/// Coordinates iPadOS 26+ `BGContinuedProcessingTask` execution and live progress updates
/// for AI agent loops and AVFoundation exports when the screen locks or another app plays video.
actor BackgroundExecutionCoordinator {
    static let shared = BackgroundExecutionCoordinator()

    enum TaskKind: String, Sendable {
        case agentTask
        case mediaExport

        var identifier: String {
            let bundleID = Bundle.main.bundleIdentifier ?? "com.t3pad.app"
            switch self {
            case .agentTask: return "\(bundleID).agentTask"
            case .mediaExport: return "\(bundleID).mediaExport"
            }
        }
    }

    private final class TaskBox: @unchecked Sendable {
        let task: BGContinuedProcessingTask
        init(_ task: BGContinuedProcessingTask) {
            self.task = task
        }
    }

    private var activeTasks: [TaskKind: TaskBox] = [:]
    private var expirationCallbacks: [TaskKind: @Sendable () async -> Void] = [:]
    private var didRegister = false

    func registerAllAtLaunch() {
        guard !didRegister else { return }
        didRegister = true

        register(kind: .agentTask)
        register(kind: .mediaExport)
    }

    private nonisolated func register(kind: TaskKind) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: kind.identifier, using: nil) { task in
            guard let continuedTask = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = TaskBox(continuedTask)
            Task {
                await self.attach(box: box, for: kind)
            }
        }
    }

    private func attach(box: TaskBox, for kind: TaskKind) {
        activeTasks[kind] = box
        box.task.progress.totalUnitCount = 100
        box.task.progress.completedUnitCount = 1

        box.task.expirationHandler = { [kind] in
            Task {
                await self.handleExpiration(for: kind)
            }
        }
    }

    private func handleExpiration(for kind: TaskKind) async {
        if let callback = expirationCallbacks.removeValue(forKey: kind) {
            await callback()
        }
        if let box = activeTasks.removeValue(forKey: kind) {
            box.task.setTaskCompleted(success: false)
        }
    }

    func beginContinuedTask(
        kind: TaskKind,
        title: String,
        subtitle: String,
        totalUnits: Int64 = 100,
        onExpire: @escaping @Sendable () async -> Void
    ) {
        expirationCallbacks[kind] = onExpire

        let request = BGContinuedProcessingTaskRequest(
            identifier: kind.identifier,
            title: title,
            subtitle: subtitle
        )
        request.strategy = .queue

        if let existing = activeTasks[kind] {
            existing.task.progress.totalUnitCount = max(1, totalUnits)
            existing.task.progress.completedUnitCount = 0
        }

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // On simulator or unsigned dev builds without background scheduler entitlement,
            // foreground + checkpoint execution still continues normally.
        }
    }

    func updateProgress(kind: TaskKind, completed: Int64, total: Int64, description: String? = nil) {
        guard let box = activeTasks[kind] else { return }
        box.task.progress.totalUnitCount = max(1, total)
        box.task.progress.completedUnitCount = min(max(0, completed), max(1, total))
        if let description {
            box.task.progress.localizedAdditionalDescription = description
        }
    }

    func completeContinuedTask(kind: TaskKind, success: Bool) {
        expirationCallbacks.removeValue(forKey: kind)
        if let box = activeTasks.removeValue(forKey: kind) {
            if success {
                box.task.progress.completedUnitCount = box.task.progress.totalUnitCount
            }
            box.task.setTaskCompleted(success: success)
        }
    }
}
