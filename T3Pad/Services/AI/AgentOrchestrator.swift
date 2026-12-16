import Foundation
import Observation

struct AgentLiveStep: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let stepNumber: Int
    var title: String
    let startedAt: Date
    var finishedAt: Date?
    var succeeded: Bool?

    var isActive: Bool { finishedAt == nil }

    func durationSeconds(at referenceDate: Date = Date()) -> Int {
        Int(max(0, (finishedAt ?? referenceDate).timeIntervalSince(startedAt)))
    }
}

@Observable
@MainActor
final class AgentOrchestrator {
    var selectedProvider: AIProvider = .gemini
    var selectedModel: String = AIProvider.gemini.defaultModel
    var selectedThinkingLevel: ThinkingLevel = .high
    var activeAccountInstanceID: String = "antigravity_2"
    var tasks: [AgentTaskItem] = []
    var messages: [ChatMessage] = []
    var isRunning: Bool = false
    var isPaused: Bool = false
    var liveStatusText: String = ""
    var stepHistory: [AgentLiveStep] = []
    var runStartedAt: Date?
    var lastCompletedSummary: String?
    var lastCompletedDurationText: String = ""
    var lastCompletedStepCount: Int = 0
    var lastCompletedWasStopped: Bool = false
    var lastCompletedSucceeded: Bool = true
    var activeTaskID: UUID?
    var lastErrorMessage: String?
    var backgroundProgressFraction: Double = 0
    var hasPendingResumableCheckpoint: Bool = false

    private let maxIterations = 40
    private var queuedTaskIDs: [UUID] = []
    private var activeCheckpoint: ActiveAgentRunCheckpoint?
    private var pauseRequestedForExpiration: Bool = false
    private var userStopRequested: Bool = false
    private var didRestoreCheckpoint = false
    private var activeDrainTask: Task<Void, Never>?
    private var accumulatedPausedSeconds: TimeInterval = 0
    private var pausedBeganAt: Date?

    var activeBadgeLabel: String {
        Self.badgeForInstance(activeAccountInstanceID)
    }

    func elapsedActiveSeconds(at now: Date = Date()) -> Int {
        guard let runStartedAt else { return 0 }
        let currentPause = (isPaused ? pausedBeganAt.map { now.timeIntervalSince($0) } : nil) ?? 0
        let elapsed = now.timeIntervalSince(runStartedAt) - accumulatedPausedSeconds - currentPause
        return max(0, Int(elapsed.rounded(.down)))
    }

    func togglePause() {
        guard isRunning else { return }
        if isPaused {
            if let pausedBeganAt {
                accumulatedPausedSeconds += max(0, Date().timeIntervalSince(pausedBeganAt))
            }
            pausedBeganAt = nil
            isPaused = false
            liveStatusText = "Wznawianie agenta (\(activeBadgeLabel))…"
        } else {
            pausedBeganAt = Date()
            isPaused = true
            liveStatusText = "Wstrzymano przez użytkownika…"
        }
    }

    func stopCurrentTask() {
        guard isRunning || isPaused else { return }
        userStopRequested = true
        if isPaused, let pausedBeganAt {
            accumulatedPausedSeconds += max(0, Date().timeIntervalSince(pausedBeganAt))
        }
        pausedBeganAt = nil
        isPaused = false
        liveStatusText = "Zatrzymywanie agenta…"
        activeDrainTask?.cancel()
        Task {
            await LLMClient.shared.cancelAllActiveRequests()
        }
    }

    private func waitIfPausedOrThrowIfCancelled() async throws {
        if userStopRequested || Task.isCancelled {
            throw CancellationError()
        }
        while isPaused {
            if userStopRequested || Task.isCancelled {
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        if userStopRequested || Task.isCancelled {
            throw CancellationError()
        }
    }

    private static func badgeForInstance(_ instanceID: String) -> String {
        switch instanceID {
        case "antigravity": return "AN"
        case "antigravity_2": return "A2"
        case "antigravity_3": return "A3"
        case "codex": return "CO"
        case "codex_2": return "C2"
        case "claudeAgent": return "Claude"
        default:
            if instanceID.hasPrefix("codex") { return "CO" }
            if instanceID.hasPrefix("claude") { return "Claude" }
            return "A2"
        }
    }

    init() {
        messages = [
            ChatMessage(
                id: UUID(),
                role: .system,
                content: "T3Pad Agent gotowy (iPad A16 · 6 GB RAM · Auto-Failover 429/503 · Tryb tła BGContinuedProcessingTask). Obsługuje Gemini 4/Neon, OpenAI Neon, NVIDIA NIM, OpenRouter, Groq, Mistral i Anthropic.",
                timestamp: Date(),
                toolName: nil
            )
        ]
    }

    func restoreCheckpointIfNeeded(workspace: WorkspaceManager, catalog: ModelCatalogService) async {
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
            activeDrainTask = Task {
                await drainQueue(workspace: workspace, catalog: catalog)
            }
        }
    }

    func selectProvider(_ provider: AIProvider, catalog: ModelCatalogService? = nil) {
        selectedProvider = provider
        if let catalog {
            selectedModel = catalog.availableModels(for: provider).first ?? provider.defaultModel
        } else {
            selectedModel = provider.defaultModel
        }
    }

    func enqueueAndRun(prompt: String, workspace: WorkspaceManager, catalog: ModelCatalogService) {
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

        if isRunning {
            Task {
                await persistCheckpoint(activeCheckpoint: activeCheckpoint)
            }
        } else {
            activeDrainTask = Task {
                await persistCheckpoint(activeCheckpoint: activeCheckpoint)
                if !isRunning {
                    await drainQueue(workspace: workspace, catalog: catalog)
                }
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

    private func drainQueue(workspace: WorkspaceManager, catalog: ModelCatalogService) async {
        isRunning = true
        isPaused = false
        userStopRequested = false
        pauseRequestedForExpiration = false
        CompletionNotificationService.shared.beginBackgroundGraceTask(reason: "T3Pad-Agent-Queue")
        defer {
            isRunning = false
            isPaused = false
            pausedBeganAt = nil
            activeTaskID = nil
            hasPendingResumableCheckpoint = false
            activeDrainTask = nil
            CompletionNotificationService.shared.endBackgroundGraceTask()
        }

        if let checkpoint = activeCheckpoint {
            await executeTask(
                taskID: checkpoint.taskID,
                workspace: workspace,
                catalog: catalog,
                resumingFrom: checkpoint
            )
            if pauseRequestedForExpiration { return }
        }

        while !queuedTaskIDs.isEmpty {
            if pauseRequestedForExpiration || userStopRequested || Task.isCancelled { break }
            let nextID = queuedTaskIDs.removeFirst()
            await persistCheckpoint(activeCheckpoint: nil)
            await executeTask(taskID: nextID, workspace: workspace, catalog: catalog, resumingFrom: nil)
        }
        if userStopRequested {
            queuedTaskIDs.removeAll()
        }
    }

    private func executeTask(
        taskID: UUID,
        workspace: WorkspaceManager,
        catalog: ModelCatalogService,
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
        isPaused = false
        pausedBeganAt = nil
        accumulatedPausedSeconds = 0
        runStartedAt = Date()
        stepHistory = []
        lastCompletedSummary = nil
        lastCompletedWasStopped = false
        lastCompletedSucceeded = true
        liveStatusText = "Łączy z \(Self.badgeForInstance(activeAccountInstanceID))…"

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

        var currentProvider = tasks[idx].provider
        var currentModel = tasks[idx].model
        var currentAccountInstance = activeAccountInstanceID
        var useOAuthBearer = false
        var currentAccountID: String? = nil
        var currentProjectID: String? = nil
        var currentKey = ""

        if let oauthCred = await OAuthSessionService.shared.validCredential(for: currentAccountInstance) {
            currentProvider = oauthCred.aiProvider
            useOAuthBearer = true
            currentAccountID = oauthCred.accountId.isEmpty ? nil : oauthCred.accountId
            currentProjectID = (oauthCred.projectId ?? "").isEmpty ? nil : oauthCred.projectId
            currentKey = oauthCred.accessToken
        } else if let fallbackOAuth = await OAuthSessionService.shared.firstFallbackCredential(
            matchingDriver: activeAccountDriverKind(currentAccountInstance),
            excluding: []
        ) {
            currentAccountInstance = fallbackOAuth.providerInstanceId
            currentProvider = fallbackOAuth.aiProvider
            useOAuthBearer = true
            currentAccountID = fallbackOAuth.accountId.isEmpty ? nil : fallbackOAuth.accountId
            currentProjectID = (fallbackOAuth.projectId ?? "").isEmpty ? nil : fallbackOAuth.projectId
            currentKey = fallbackOAuth.accessToken
        } else {
            currentKey = await KeychainStore.shared.loadSecret(for: currentProvider.keychainKey) ?? ""
            if currentKey.isEmpty, catalog.autoFailoverEnabled,
               let fallback = await nextFailoverCandidate(excluding: [], catalog: catalog) {
                currentProvider = fallback.provider
                currentModel = fallback.model
                currentKey = fallback.apiKey
            }
        }

        if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
            tasks[currentIdx].provider = currentProvider
            tasks[currentIdx].model = currentModel
        }

        guard !currentKey.isEmpty else {
            let errText = "Brak aktywnej sesji OAuth z PC (AN/A2/A3/CO/C2/Claude) oraz brak zapasowego klucza API. Sparuj iPada z mostkiem PC lub dodaj klucz w Ustawieniach."
            tasks[idx].status = .failed
            tasks[idx].summary = errText
            tasks[idx].updatedAt = Date()
            lastErrorMessage = errText
            messages.append(ChatMessage(id: UUID(), role: .system, content: errText, timestamp: Date(), toolName: nil))
            await persistCheckpoint(activeCheckpoint: nil)
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
            return
        }

        var repoMemorySections: [String] = []
        for memoryFile in ["AGENTS.md", "CLAUDE.md", "PROJECT_CONTEXT.md"] {
            if let text = try? await workspace.fileActor.readRawTextForEditor(projectRoot: projectRoot, relativePath: memoryFile),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let bounded = String(text.prefix(12_000))
                repoMemorySections.append("### \(memoryFile)\n\(bounded)")
            }
        }
        let repoMemoryAppendix = repoMemorySections.isEmpty
            ? ""
            : "\n\n=== PAMIĘĆ REPOZYTORIUM I OBOWIĄZKOWE REGUŁY PROJEKTU ===\n" + repoMemorySections.joined(separator: "\n\n")

        let systemPrompt = """
        Jesteś starszym inżynierem T3 Code działającym lokalnie w aplikacji T3Pad na iPadzie (A16, 6 GB RAM, iPadOS 27).
        Pracujesz bezpośrednio na folderze projektu. Używaj wyłącznie dostępnych narzędzi plikowych i GitHub:
        list_files, read_file (zawsze używaj małych zakresów start_line/end_line, ale przed każdą edycją przeczytaj pełny modyfikowany plik), write_file, patch_file, delete_file, search_text, fetch_web_asset, github_commit_and_push.
        Odpowiadaj zwięźle po polsku. Zanim zmienisz plik, odczytaj cały plik. Gdy zakończysz zmiany w repozytorium GitHub, zaktualizuj kronikę (PROJECT_CONTEXT.md, CHANGELOG.md, README.md) oraz wypchnij zmiany narzędziem github_commit_and_push.
        """ + repoMemoryAppendix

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
                if pauseRequestedForExpiration && !userStopRequested {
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

                try await waitIfPausedOrThrowIfCancelled()

                let badge = Self.badgeForInstance(currentAccountInstance)
                liveStatusText = "Łączy z \(badge) (\(currentModel))…"
                let modelStepNumber = stepHistory.count + 1
                let modelStepID = UUID()
                stepHistory.append(AgentLiveStep(
                    id: modelStepID,
                    stepNumber: modelStepNumber,
                    title: "Myśli (\(selectedThinkingLevel.rawValue)) • \(badge) (\(currentModel))",
                    startedAt: Date(),
                    finishedAt: nil,
                    succeeded: nil
                ))

                await BackgroundExecutionCoordinator.shared.updateProgress(
                    kind: .agentTask,
                    completed: Int64(iteration),
                    total: Int64(maxIterations),
                    description: "Krok \(iteration + 1)/\(maxIterations)"
                )
                backgroundProgressFraction = Double(iteration + 1) / Double(maxIterations)
                liveStatusText = "Myśli (\(selectedThinkingLevel.rawValue)) • \(badge)…"

                let stepResult = try await runStepWithFailover(
                    provider: &currentProvider,
                    model: &currentModel,
                    apiKey: &currentKey,
                    accountInstanceID: &currentAccountInstance,
                    useOAuthBearer: &useOAuthBearer,
                    accountID: &currentAccountID,
                    projectID: &currentProjectID,
                    taskID: taskID,
                    systemPrompt: systemPrompt,
                    turns: turns,
                    catalog: catalog
                )

                if let sIdx = stepHistory.firstIndex(where: { $0.id == modelStepID }) {
                    stepHistory[sIdx].finishedAt = Date()
                    stepHistory[sIdx].succeeded = true
                }
                if let usage = stepResult.tokenUsage {
                    TokenUsageStore.shared.recordLocalUsage(
                        driverKind: activeAccountDriverKind(currentAccountInstance),
                        accountBadge: Self.badgeForInstance(currentAccountInstance),
                        model: currentModel,
                        usage: usage,
                        sessionID: taskID
                    )
                }

                try await waitIfPausedOrThrowIfCancelled()

                if stepResult.toolCalls.isEmpty {
                    let finalAnswer = stepResult.assistantText.isEmpty
                        ? "Zadanie zakończone."
                        : stepResult.assistantText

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

                    let totalDuration = elapsedActiveSeconds()
                    let durationLabel = CompletionNotificationService.formatDuration(totalDuration)
                    let totalSteps = stepHistory.count
                    lastCompletedDurationText = durationLabel
                    lastCompletedStepCount = totalSteps
                    lastCompletedWasStopped = false
                    lastCompletedSucceeded = true
                    lastCompletedSummary = "Ukończono w \(durationLabel) • \(totalSteps) \(totalSteps == 1 ? "krok" : (totalSteps < 5 ? "kroki" : "kroków"))"
                    liveStatusText = ""

                    CompletionNotificationService.shared.notifyAgentRunCompleted(
                        title: taskTitle,
                        modelName: currentModel,
                        durationSeconds: totalDuration,
                        stepCount: totalSteps,
                        succeeded: true,
                        wasStopped: false
                    )
                    await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: true)
                    return
                }

                turns.append(LLMConversationTurn(
                    role: .assistant,
                    text: stepResult.assistantText,
                    toolCalls: stepResult.toolCalls,
                    toolOutputs: [],
                    thoughtParts: stepResult.thoughtParts
                ))

                var outputs: [LLMToolOutput] = []
                for call in stepResult.toolCalls {
                    try await waitIfPausedOrThrowIfCancelled()

                    let toolStatus = Self.describeToolCallStatus(name: call.name, argumentsJSON: call.argumentsJSON)
                    liveStatusText = toolStatus
                    let toolStepID = UUID()
                    stepHistory.append(AgentLiveStep(
                        id: toolStepID,
                        stepNumber: stepHistory.count + 1,
                        title: toolStatus,
                        startedAt: Date(),
                        finishedAt: nil,
                        succeeded: nil
                    ))

                    let execution = await executeSingleTool(
                        call: call,
                        projectRoot: projectRoot,
                        workspace: workspace
                    )

                    if let sIdx = stepHistory.firstIndex(where: { $0.id == toolStepID }) {
                        stepHistory[sIdx].finishedAt = Date()
                        stepHistory[sIdx].succeeded = execution.succeeded
                    }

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
            let totalDuration = elapsedActiveSeconds()
            let durationLabel = CompletionNotificationService.formatDuration(totalDuration)
            let totalSteps = stepHistory.count
            lastCompletedDurationText = durationLabel
            lastCompletedStepCount = totalSteps
            lastCompletedWasStopped = false
            lastCompletedSucceeded = true
            lastCompletedSummary = "Ukończono w \(durationLabel) • \(totalSteps) kroków"
            liveStatusText = ""
            CompletionNotificationService.shared.notifyAgentRunCompleted(
                title: taskTitle,
                modelName: currentModel,
                durationSeconds: totalDuration,
                stepCount: totalSteps,
                succeeded: true,
                wasStopped: false
            )
            await AgentCheckpointStore.shared.clearTaskCheckpoint(taskID: taskID)
            await persistCheckpoint(activeCheckpoint: nil)
            await workspace.refreshFiles()
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: true)
        } catch {
            let nsErr = error as NSError
            let isUserCancel = userStopRequested || error is CancellationError || (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled)
            let totalDuration = elapsedActiveSeconds()
            let durationLabel = CompletionNotificationService.formatDuration(totalDuration)
            let totalSteps = stepHistory.count

            for idx in stepHistory.indices where stepHistory[idx].isActive {
                stepHistory[idx].finishedAt = Date()
                stepHistory[idx].succeeded = false
            }

            if isUserCancel {
                let stopMsg = "Zadanie zatrzymane przez użytkownika po \(durationLabel)."
                lastErrorMessage = nil
                lastCompletedDurationText = durationLabel
                lastCompletedStepCount = totalSteps
                lastCompletedWasStopped = true
                lastCompletedSucceeded = false
                lastCompletedSummary = "Zatrzymano po \(durationLabel) • \(totalSteps) kroków"
                liveStatusText = ""
                if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                    tasks[currentIdx].status = .completed
                    tasks[currentIdx].summary = stopMsg
                    tasks[currentIdx].touchedFiles = touchedFiles.sorted()
                    tasks[currentIdx].diffs = collectedDiffs
                    tasks[currentIdx].updatedAt = Date()
                }
                messages.append(ChatMessage(
                    id: UUID(),
                    role: .system,
                    content: stopMsg,
                    timestamp: Date(),
                    toolName: nil
                ))
                CompletionNotificationService.shared.notifyAgentRunCompleted(
                    title: taskTitle,
                    modelName: currentModel,
                    durationSeconds: totalDuration,
                    stepCount: totalSteps,
                    succeeded: false,
                    wasStopped: true
                )
            } else {
                let msg = error.localizedDescription
                lastErrorMessage = msg
                lastCompletedDurationText = durationLabel
                lastCompletedStepCount = totalSteps
                lastCompletedWasStopped = false
                lastCompletedSucceeded = false
                lastCompletedSummary = "Błąd po \(durationLabel) • \(totalSteps) kroków"
                liveStatusText = ""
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
                CompletionNotificationService.shared.notifyAgentRunCompleted(
                    title: taskTitle,
                    modelName: currentModel,
                    durationSeconds: totalDuration,
                    stepCount: totalSteps,
                    succeeded: false,
                    wasStopped: false
                )
            }
            await persistCheckpoint(activeCheckpoint: nil)
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
        }
    }

    private static func describeToolCallStatus(name: String, argumentsJSON: String) -> String {
        let data = Data(argumentsJSON.utf8)
        let args = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let path = (args["path"] as? String) ?? (args["subdirectory"] as? String) ?? ""
        let shortName = path.split(separator: "/").last.map(String.init) ?? path

        switch name {
        case "list_files":
            return shortName.isEmpty ? "Skanuje strukturę plików…" : "Przegląda katalog \(shortName)…"
        case "read_file":
            return shortName.isEmpty ? "Czyta plik projektu…" : "Czyta \(shortName)…"
        case "write_file", "patch_file":
            return shortName.isEmpty ? "Zapisuje zmiany…" : "Zapisuje zmiany w \(shortName)…"
        case "delete_file":
            return shortName.isEmpty ? "Usuwa plik…" : "Usuwa \(shortName)…"
        case "search_text":
            let query = (args["query"] as? String) ?? ""
            return query.isEmpty ? "Przeszukuje kod źródłowy…" : "Szuka „\(query.prefix(24))”…"
        case "fetch_web_asset":
            return "Pobiera zasób sieciowy…"
        case "github_commit_and_push":
            return "Wypycha commit na GitHub…"
        default:
            return "Wykonuje \(name)…"
        }
    }

    private func activeAccountDriverKind(_ instanceID: String) -> String {
        if instanceID.hasPrefix("codex") { return "codex" }
        if instanceID.hasPrefix("claude") { return "claudeAgent" }
        return "antigravity"
    }

    private func runStepWithFailover(
        provider: inout AIProvider,
        model: inout String,
        apiKey: inout String,
        accountInstanceID: inout String,
        useOAuthBearer: inout Bool,
        accountID: inout String?,
        projectID: inout String?,
        taskID: UUID,
        systemPrompt: String,
        turns: [LLMConversationTurn],
        catalog: ModelCatalogService
    ) async throws -> LLMStepResponse {
        var attemptedProviders = Set<AIProvider>()
        var attemptedAccounts = Set<String>()
        var didTryRefreshCurrent = false

        while true {
            attemptedAccounts.insert(accountInstanceID)
            let baseURL = catalog.baseURL(for: provider)
            do {
                return try await LLMClient.shared.runAgentStep(
                    provider: provider,
                    baseURL: baseURL,
                    model: model,
                    apiKey: apiKey,
                    useOAuthBearer: useOAuthBearer,
                    accountID: accountID,
                    projectID: projectID,
                    systemPrompt: systemPrompt,
                    turns: turns
                )
            } catch let err as LLMClientError {
                let code = err.httpStatusCode ?? 0
                // Auto-refresh expired OAuth access token first on 401/403 before failing over
                if useOAuthBearer && (code == 401 || code == 403) && !didTryRefreshCurrent {
                    didTryRefreshCurrent = true
                    if let refreshed = await OAuthSessionService.shared.validCredential(for: accountInstanceID, forceRefresh: true) {
                        apiKey = refreshed.accessToken
                        if let pid = refreshed.projectId, !pid.isEmpty { projectID = pid }
                        if !refreshed.accountId.isEmpty { accountID = refreshed.accountId }
                        continue
                    }
                }

                // Rotate synced OAuth accounts first (e.g. A2 -> A3 -> AN -> CO) on 429/503/401/403
                if (err.isRateLimitOrUnavailable || code == 401 || code == 403) && catalog.autoFailoverEnabled {
                    if let nextOAuth = await OAuthSessionService.shared.firstFallbackCredential(
                        matchingDriver: activeAccountDriverKind(accountInstanceID),
                        excluding: attemptedAccounts
                    ) {
                        let prevInst = accountInstanceID
                        accountInstanceID = nextOAuth.providerInstanceId
                        provider = nextOAuth.aiProvider
                        apiKey = nextOAuth.accessToken
                        useOAuthBearer = true
                        accountID = nextOAuth.accountId.isEmpty ? nil : nextOAuth.accountId
                        projectID = (nextOAuth.projectId ?? "").isEmpty ? nil : nextOAuth.projectId
                        didTryRefreshCurrent = false
                        messages.append(ChatMessage(
                            id: UUID(),
                            role: .system,
                            content: "iPad Direct Auto-Failover (HTTP \(code) z \(prevInst)): przełączono na konto \(nextOAuth.accountBadge).",
                            timestamp: Date(),
                            toolName: nil
                        ))
                        continue
                    }

                    // Fallback to manual BYOK API keys if configured
                    attemptedProviders.insert(provider)
                    if let candidate = await nextFailoverCandidate(excluding: attemptedProviders, catalog: catalog) {
                        let previousName = provider.shortName
                        provider = candidate.provider
                        model = candidate.model
                        apiKey = candidate.apiKey
                        useOAuthBearer = false
                        accountID = nil
                        projectID = nil
                        if let currentIdx = tasks.firstIndex(where: { $0.id == taskID }) {
                            tasks[currentIdx].provider = provider
                            tasks[currentIdx].model = model
                        }
                        messages.append(ChatMessage(
                            id: UUID(),
                            role: .system,
                            content: "Auto-Failover (HTTP \(code) z \(previousName)): przełączono na zapasowy klucz \(provider.shortName) (\(model)).",
                            timestamp: Date(),
                            toolName: nil
                        ))
                        continue
                    }
                }
                throw err
            }
        }
    }

    private func nextFailoverCandidate(
        excluding attempted: Set<AIProvider>,
        catalog: ModelCatalogService
    ) async -> (provider: AIProvider, model: String, apiKey: String)? {
        for candidate in AIProvider.failoverPriority where !attempted.contains(candidate) {
            if let key = await KeychainStore.shared.loadSecret(for: candidate.keychainKey),
               !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let model = catalog.availableModels(for: candidate).first ?? candidate.defaultModel
                return (candidate, model, key)
            }
        }
        return nil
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

            case "github_commit_and_push":
                let message = (args["commit_message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let finalMsg = message.isEmpty ? "chore: update project from T3Pad" : message
                let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) ?? ""
                guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return ("Błąd github_commit_and_push: brak GitHub PAT w Ustawieniach (Keychain).", nil, false)
                }
                let owner = workspace.activeProject?.githubOwner ?? "DyskHITACHI"
                let repo = workspace.activeProject?.githubRepo ?? "T3Pad"
                let branch = workspace.activeProject?.githubBranch ?? "main"
                let sha = try await GitHubClient.shared.commitAndPushChanges(
                    owner: owner,
                    repo: repo,
                    branch: branch,
                    commitMessage: finalMsg,
                    token: token,
                    projectRoot: projectRoot,
                    fileActor: workspace.fileActor
                )
                if let newDesc = args["repo_description"] as? String, !newDesc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try? await GitHubClient.shared.updateRepositoryAbout(owner: owner, repo: repo, description: newDesc, token: token)
                }
                await workspace.refreshFiles()
                return ("Wypchnięto commit \(sha.prefix(7)) do \(owner)/\(repo) (\(branch)).", nil, true)

            default:
                return ("Nieznane narzędzie: \(call.name)", nil, false)
            }
        } catch {
            return ("Błąd narzędzia \(call.name): \(error.localizedDescription)", nil, false)
        }
    }
}
