import Foundation
import Observation

@Observable
@MainActor
final class AgentOrchestrator {
    var selectedProvider: AIProvider = .gemini
    var selectedModel: String = AIProvider.gemini.defaultModel
    var tasks: [AgentTaskItem] = []
    var messages: [ChatMessage] = []
    var isRunning: Bool = false
    var activeTaskID: UUID?
    var lastErrorMessage: String?
    var backgroundProgressFraction: Double = 0
    var hasPendingResumableCheckpoint: Bool = false

    private let maxIterations = 12
    private var queuedTaskIDs: [UUID] = []
    private var activeCheckpoint: ActiveAgentRunCheckpoint?
    private var pauseRequestedForExpiration: Bool = false
    private var didRestoreCheckpoint = false

    init() {
        messages = [
            ChatMessage(
                id: UUID(),
                role: .system,
                content: "T3Pad Agent gotowy (iPad A16 · 6 GB RAM · Routing BYOK Cloud API · Tryb tła BGContinuedProcessingTask). Wpisz zadanie, a agent wykona je nawet przy zablokowanym ekranie.",
                timestamp: Date(),
                toolName: nil
            )
        ]
    }

    func restoreCheckpointIfNeeded(workspace: WorkspaceManager) async {
        guard !didRestoreCheckpoint else { return }
        didRestoreCheckpoint = true

        guard let snapshot = await AgentCheckpointStore.shared.loadSnapshot() else { return }
        if !snapshot.tasks.isEmpty {
            tasks = snapshot.tasks
        }
        if !snapshot.messages.isEmpty {
            messages = snapshot.messages
        }
        queuedTaskIDs = snapshot.queuedTaskIDs
        activeCheckpoint = snapshot.activeCheckpoint
        hasPendingResumableCheckpoint = snapshot.activeCheckpoint != nil || !queuedTaskIDs.isEmpty

        if hasPendingResumableCheckpoint && !isRunning {
            messages.append(ChatMessage(
                id: UUID(),
                role: .system,
                content: "Przywrócono punkt kontrolny agenta z dysku. Wznawianie przerwanej kolejki...",
                timestamp: Date(),
                toolName: nil
            ))
            await drainQueue(workspace: workspace)
        }
    }

    func selectProvider(_ provider: AIProvider) {
        selectedProvider = provider
        selectedModel = provider.defaultModel
    }

    func enqueueAndRun(prompt: String, workspace: WorkspaceManager) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let taskTitle = String(trimmed.prefix(56))
        let taskItem = AgentTaskItem(
            id: UUID(),
            title: taskTitle,
            prompt: trimmed,
            provider: selectedProvider,
            model: selectedModel,
            status: .queued,
            createdAt: Date(),
            updatedAt: Date(),
            summary: "Oczekuje w kolejce zadań T3...",
            touchedFiles: [],
            diffs: [],
            toolCalls: []
        )
        tasks.insert(taskItem, at: 0)
        queuedTaskIDs.append(taskItem.id)
        messages.append(ChatMessage(
            id: UUID(),
            role: .user,
            content: trimmed,
            timestamp: Date(),
            toolName: nil
        ))

        Task {
            await persistCheckpoint(activeCheckpoint: activeCheckpoint)
            if !isRunning {
                await drainQueue(workspace: workspace)
            }
        }
    }

    func markTaskCompleted(_ taskID: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[idx].status = .completed
        tasks[idx].updatedAt = Date()
        Task {
            await persistCheckpoint(activeCheckpoint: activeCheckpoint)
        }
    }

    func requestGracefulPauseForExpiration() {
        pauseRequestedForExpiration = true
    }

    private func persistCheckpoint(activeCheckpoint: ActiveAgentRunCheckpoint?) async {
        self.activeCheckpoint = activeCheckpoint
        let snapshot = AgentOrchestratorSnapshot(
            tasks: Array(tasks.prefix(40)),
            messages: Array(messages.suffix(80)),
            queuedTaskIDs: queuedTaskIDs,
            activeCheckpoint: activeCheckpoint,
            savedAt: Date()
        )
        try? await AgentCheckpointStore.shared.saveSnapshot(snapshot)
    }

    private func drainQueue(workspace: WorkspaceManager) async {
        isRunning = true
        pauseRequestedForExpiration = false
        defer {
            isRunning = false
            activeTaskID = nil
            hasPendingResumableCheckpoint = false
        }

        if let checkpoint = activeCheckpoint {
            await executeTask(
                taskID: checkpoint.taskID,
                workspace: workspace,
                resumingFrom: checkpoint
            )
            if pauseRequestedForExpiration { return }
        }

        while !queuedTaskIDs.isEmpty {
            if pauseRequestedForExpiration { break }
            let nextID = queuedTaskIDs.removeFirst()
            await persistCheckpoint(activeCheckpoint: nil)
            await executeTask(taskID: nextID, workspace: workspace, resumingFrom: nil)
        }
    }

    private func executeTask(
        taskID: UUID,
        workspace: WorkspaceManager,
        resumingFrom checkpoint: ActiveAgentRunCheckpoint?
    ) async {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            await persistCheckpoint(activeCheckpoint: nil)
            return
        }
        guard let projectRoot = workspace.activeProjectRoot,
              let activeProject = workspace.activeProject else {
            tasks[idx].status = .failed
            tasks[idx].summary = "Brak aktywnego projektu."
            await persistCheckpoint(activeCheckpoint: nil)
            return
        }

        activeTaskID = taskID
        tasks[idx].status = .inProgress
        tasks[idx].updatedAt = Date()
        tasks[idx].summary = checkpoint == nil
            ? "Analiza workspace i wywołania narzędzi..."
            : "Wznowiono z punktu kontrolnego (krok \(checkpoint!.iteration + 1))..."
        lastErrorMessage = nil
        backgroundProgressFraction = Double(checkpoint?.iteration ?? 0) / Double(maxIterations)

        let taskTitle = tasks[idx].title
        await BackgroundExecutionCoordinator.shared.beginContinuedTask(
            kind: .agentTask,
            title: "T3Pad Agent: \(taskTitle)",
            subtitle: "Przetwarzanie narzędzi lokalnych i API AI",
            totalUnits: Int64(maxIterations)
        ) { [weak self] in
            await MainActor.run { [weak self] in
                self?.requestGracefulPauseForExpiration()
            }
        }

        let provider = tasks[idx].provider
        let model = tasks[idx].model
        guard let apiKey = await KeychainStore.shared.loadSecret(for: provider.keychainKey), !apiKey.isEmpty else {
            let errText = LLMClientError.missingAPIKey(provider).localizedDescription
            tasks[idx].status = .failed
            tasks[idx].summary = errText
            tasks[idx].updatedAt = Date()
            lastErrorMessage = errText
            messages.append(ChatMessage(id: UUID(), role: .system, content: errText, timestamp: Date(), toolName: nil))
            await persistCheckpoint(activeCheckpoint: nil)
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
            return
        }

        let systemPrompt = """
        Jesteś starszym inżynierem T3 Code działającym lokalnie w aplikacji T3Pad na iPadzie (A16, 6 GB RAM, iPadOS 27).
        Pracujesz bezpośrednio na folderze projektu. Używaj wyłącznie dostępnych narzędzi plikowych:
        list_files, read_file (zawsze używaj małych zakresów start_line/end_line), write_file, patch_file, delete_file, search_text, fetch_web_asset.
        Odpowiadaj zwięźle po polsku. Zanim zmienisz plik, odczytaj go. Gdy zakończysz zmiany, podsumuj zmodyfikowane pliki.
        """

        var turns = checkpoint?.turns ?? [
            LLMConversationTurn(role: .user, text: tasks[idx].prompt, toolCalls: [], toolOutputs: [])
        ]
        var collectedDiffs = checkpoint?.collectedDiffs ?? []
        var touchedFiles = Set(checkpoint?.touchedFiles ?? [])
        let startIteration = checkpoint?.iteration ?? 0

        await persistCheckpoint(activeCheckpoint: ActiveAgentRunCheckpoint(
            taskID: taskID,
            projectID: activeProject.id,
            iteration: startIteration,
            turns: turns,
            collectedDiffs: collectedDiffs,
            touchedFiles: touchedFiles.sorted(),
            updatedAt: Date()
        ))

        do {
            for iteration in startIteration..<maxIterations {
                if pauseRequestedForExpiration || Task.isCancelled {
                    let pausedCheckpoint = ActiveAgentRunCheckpoint(
                        taskID: taskID,
                        projectID: activeProject.id,
                        iteration: iteration,
                        turns: turns,
                        collectedDiffs: collectedDiffs,
                        touchedFiles: touchedFiles.sorted(),
                        updatedAt: Date()
                    )
                    if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                        tasks[currentIdx].summary = "Wstrzymano bezpiecznie przez system (punkt kontrolny krok \(iteration)). Wznowi się automatycznie."
                        tasks[currentIdx].status = .queued
                        tasks[currentIdx].updatedAt = Date()
                    }
                    await persistCheckpoint(activeCheckpoint: pausedCheckpoint)
                    await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
                    return
                }

                await BackgroundExecutionCoordinator.shared.updateProgress(
                    kind: .agentTask,
                    completed: Int64(iteration),
                    total: Int64(maxIterations),
                    description: "Krok \(iteration + 1)/\(maxIterations)"
                )
                backgroundProgressFraction = Double(iteration + 1) / Double(maxIterations)

                let response = try await LLMClient.shared.runAgentStep(
                    provider: provider,
                    model: model,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    turns: turns
                )

                if response.toolCalls.isEmpty {
                    let finalAnswer = response.assistantText.isEmpty
                        ? "Zadanie zakończone."
                        : response.assistantText

                    messages.append(ChatMessage(
                        id: UUID(),
                        role: .assistant,
                        content: finalAnswer,
                        timestamp: Date(),
                        toolName: nil
                    ))

                    if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                        tasks[currentIdx].summary = finalAnswer
                        tasks[currentIdx].touchedFiles = touchedFiles.sorted()
                        tasks[currentIdx].diffs = collectedDiffs
                        tasks[currentIdx].status = collectedDiffs.isEmpty ? .completed : .diffReady
                        tasks[currentIdx].updatedAt = Date()
                    }
                    await AgentCheckpointStore.shared.clearTaskCheckpoint(taskID: taskID)
                    await persistCheckpoint(activeCheckpoint: nil)
                    await workspace.refreshFiles()
                    backgroundProgressFraction = 1.0
                    await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: true)
                    return
                }

                turns.append(LLMConversationTurn(
                    role: .assistant,
                    text: response.assistantText,
                    toolCalls: response.toolCalls,
                    toolOutputs: []
                ))

                var outputs: [LLMToolOutput] = []
                for call in response.toolCalls {
                    let execution = await executeSingleTool(
                        call: call,
                        projectRoot: projectRoot,
                        workspace: workspace
                    )

                    if let diff = execution.diff {
                        if let existingIdx = collectedDiffs.firstIndex(where: { $0.relativePath == diff.relativePath }) {
                            collectedDiffs[existingIdx] = diff
                        } else {
                            collectedDiffs.append(diff)
                        }
                        touchedFiles.insert(diff.relativePath)
                        workspace.upsertDiff(diff)
                    }

                    let record = ToolCallRecord(
                        id: UUID(),
                        toolName: call.name,
                        argumentsSummary: String(call.argumentsJSON.prefix(140)),
                        resultSummary: String(execution.output.prefix(200)),
                        succeeded: execution.succeeded,
                        timestamp: Date()
                    )
                    if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                        tasks[currentIdx].toolCalls.append(record)
                        tasks[currentIdx].updatedAt = Date()
                    }

                    messages.append(ChatMessage(
                        id: UUID(),
                        role: .tool,
                        content: "\(call.name): \(execution.output.prefix(240))",
                        timestamp: Date(),
                        toolName: call.name
                    ))

                    outputs.append(LLMToolOutput(
                        callID: call.id,
                        name: call.name,
                        outputText: execution.output
                    ))

                    // Persist after every completed tool call so zero tokens/work are lost on suspension
                    await persistCheckpoint(activeCheckpoint: ActiveAgentRunCheckpoint(
                        taskID: taskID,
                        projectID: activeProject.id,
                        iteration: iteration,
                        turns: turns,
                        collectedDiffs: collectedDiffs,
                        touchedFiles: touchedFiles.sorted(),
                        updatedAt: Date()
                    ))
                }

                turns.append(LLMConversationTurn(
                    role: .user,
                    text: "",
                    toolCalls: [],
                    toolOutputs: outputs
                ))

                await persistCheckpoint(activeCheckpoint: ActiveAgentRunCheckpoint(
                    taskID: taskID,
                    projectID: activeProject.id,
                    iteration: iteration + 1,
                    turns: turns,
                    collectedDiffs: collectedDiffs,
                    touchedFiles: touchedFiles.sorted(),
                    updatedAt: Date()
                ))
            }

            if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[currentIdx].summary = "Osiągnięto limit \(maxIterations) kroków narzędziowych."
                tasks[currentIdx].touchedFiles = touchedFiles.sorted()
                tasks[currentIdx].diffs = collectedDiffs
                tasks[currentIdx].status = collectedDiffs.isEmpty ? .completed : .diffReady
                tasks[currentIdx].updatedAt = Date()
            }
            await AgentCheckpointStore.shared.clearTaskCheckpoint(taskID: taskID)
            await persistCheckpoint(activeCheckpoint: nil)
            await workspace.refreshFiles()
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: true)
        } catch {
            let msg = error.localizedDescription
            lastErrorMessage = msg
            if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[currentIdx].status = .failed
                tasks[currentIdx].summary = msg
                tasks[currentIdx].updatedAt = Date()
            }
            messages.append(ChatMessage(
                id: UUID(),
                role: .system,
                content: "Błąd agenta: \(msg)",
                timestamp: Date(),
                toolName: nil
            ))
            await persistCheckpoint(activeCheckpoint: nil)
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
        }
    }

    private func executeSingleTool(
        call: LLMToolCall,
        projectRoot: URL,
        workspace: WorkspaceManager
    ) async -> (output: String, diff: FileDiff?, succeeded: Bool) {
        let args = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]

        do {
            switch call.name {
            case "list_files":
                let subdir = args["subdirectory"] as? String ?? ""
                let nodes = try await workspace.fileActor.listFiles(projectRoot: projectRoot, subdirectory: subdir)
                let lines = nodes.prefix(250).map { node in
                    let kind = node.isDirectory ? "[DIR]" : (node.isBinary ? "[BIN \(node.sizeBytes)B]" : "[\(node.sizeBytes)B]")
                    return "\(node.relativePath) \(kind)"
                }
                return (lines.isEmpty ? "(pusty katalog)" : lines.joined(separator: "\n"), nil, true)

            case "read_file":
                let path = args["path"] as? String ?? ""
                let startLine = args["start_line"] as? Int
                let endLine = args["end_line"] as? Int
                let slice = try await workspace.fileActor.readFileSlice(
                    projectRoot: projectRoot,
                    relativePath: path,
                    startLine: startLine,
                    endLine: endLine
                )
                let header = "Plik \(path) (\(slice.sizeBytes) B, linie \(slice.startLine)-\(slice.endLine) z \(slice.totalLines)):\n"
                return (header + slice.content, nil, true)

            case "write_file":
                let path = args["path"] as? String ?? ""
                let content = args["content"] as? String ?? ""
                let diff = try await workspace.fileActor.writeFile(projectRoot: projectRoot, relativePath: path, content: content)
                workspace.bumpRevision()
                if workspace.selectedFilePath == path {
                    workspace.editorText = content
                }
                return ("Zapisano \(path) (+\(diff.additions)/-\(diff.deletions)).", diff, true)

            case "patch_file":
                let path = args["path"] as? String ?? ""
                let target = args["target"] as? String ?? ""
                let replacement = args["replacement"] as? String ?? ""
                let diff = try await workspace.fileActor.patchFile(
                    projectRoot: projectRoot,
                    relativePath: path,
                    target: target,
                    replacement: replacement
                )
                workspace.bumpRevision()
                if workspace.selectedFilePath == path {
                    await workspace.openFile(relativePath: path)
                }
                return ("Załatano \(path) (+\(diff.additions)/-\(diff.deletions)).", diff, true)

            case "delete_file":
                let path = args["path"] as? String ?? ""
                let diff = try await workspace.fileActor.deleteFile(projectRoot: projectRoot, relativePath: path)
                workspace.bumpRevision()
                return ("Usunięto \(path).", diff, true)

            case "search_text":
                let query = args["query"] as? String ?? ""
                let subdir = args["subdirectory"] as? String ?? ""
                let hits = try await workspace.fileActor.searchText(projectRoot: projectRoot, query: query, subdirectory: subdir)
                return (hits.isEmpty ? "Brak dopasowań dla: \(query)" : hits.joined(separator: "\n"), nil, true)

            case "fetch_web_asset":
                let url = args["url"] as? String ?? ""
                let savePath = args["save_path"] as? String
                let result = try await workspace.fileActor.fetchWebAsset(projectRoot: projectRoot, urlString: url, savePath: savePath)
                if savePath != nil {
                    workspace.bumpRevision()
                }
                return (result, nil, true)

            default:
                return ("Nieznane narzędzie: \(call.name)", nil, false)
            }
        } catch {
            return ("Błąd narzędzia \(call.name): \(error.localizedDescription)", nil, false)
        }
    }
}
