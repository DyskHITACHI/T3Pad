import SwiftUI
import UIKit

struct CodeAndAgentView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var bridge: T3BridgeSyncService

    var showCodePane: Bool = true
    @Binding var codePaneRatio: CGFloat
    var onCollapseCodePane: () -> Void = {}
    var onDoubleTapResetRatio: () -> Void = {}

    @State private var promptInput: String = ""
    @State private var showModelPopover: Bool = false
    @State private var usePCBridgeExecution: Bool = true
    @State private var dragStartRatio: CGFloat?
    @State private var didHapticAtMidpoint: Bool = false

    private var effectiveModeIsPCHost: Bool {
        bridge.isConnected && bridge.selectedThreadId != nil && usePCBridgeExecution
    }

    var body: some View {
        GeometryReader { geo in
            let totalWidth = max(320, geo.size.width)
            let codeWidth = showCodePane ? max(200, min(totalWidth - 280, totalWidth * codePaneRatio)) : 0

            HStack(spacing: 0) {
                if showCodePane {
                    codeEditorPane
                        .frame(width: codeWidth, height: geo.size.height)

                    bottomSplitHandle(totalWidth: totalWidth)
                }

                chatMainPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var codeEditorPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: bridge.remotePreviewFilename != nil && workspace.selectedFilePath == nil ? "desktopcomputer" : "doc.plaintext")
                    .foregroundStyle(T3Theme.textSecondary)
                Text(workspace.selectedFilePath ?? bridge.remotePreviewFilename ?? "Wybierz plik lokalny lub z projektu PC")
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(T3Theme.textPrimary)
                    .lineLimit(1)
                if workspace.isDirty {
                    Text("• niezapisane")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                if bridge.remotePreviewFilename != nil && workspace.selectedFilePath == nil {
                    Button("Zamknij") {
                        bridge.remotePreviewFilename = nil
                        bridge.remotePreviewContent = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if workspace.selectedFilePath != nil {
                    Button("Zapisz") {
                        Task { await workspace.saveCurrentFile() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!workspace.isDirty)
                }

                Button {
                    onCollapseCodePane()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(T3Theme.textSecondary)
                        .padding(6)
                        .background(T3Theme.subtleSurface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(T3Theme.elevatedCard)

            Divider().background(T3Theme.border)

            if let remoteText = bridge.remotePreviewContent, workspace.selectedFilePath == nil {
                ScrollView {
                    Text(remoteText)
                        .font(.system(size: 13.5, design: .monospaced))
                        .foregroundStyle(T3Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .background(T3Theme.background)
            } else if let err = workspace.editorError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.shield")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(err)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
                .background(T3Theme.background)
            } else if workspace.selectedFilePath != nil {
                TextEditor(text: $workspace.editorText)
                    .font(.system(size: 13.5, design: .monospaced))
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(T3Theme.background)
                    .onChange(of: workspace.editorText) { _, _ in
                        workspace.isDirty = true
                    }
            } else {
                ContentUnavailableView(
                    "Brak otwartego pliku",
                    systemImage: "doc.text",
                    description: Text("Wybierz plik po lewej lub kliknij +, aby utworzyć projekt w Documents/Projects.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(T3Theme.background)
            }
        }
    }

    private func bottomSplitHandle(totalWidth: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(T3Theme.border)
                .frame(width: 1)

            // Bottom pill grabber right above the composer input bar
            Capsule()
                .fill(T3Theme.textSecondary.opacity(0.75))
                .frame(width: 6, height: 42)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .padding(.bottom, 108)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if dragStartRatio == nil {
                                dragStartRatio = codePaneRatio
                                didHapticAtMidpoint = false
                            }
                            let start = dragStartRatio ?? codePaneRatio
                            let proposed = start + (value.translation.width / totalWidth)
                            if proposed < 0.14 {
                                dragStartRatio = nil
                                onCollapseCodePane()
                                return
                            }
                            let clamped = max(0.22, min(0.72, proposed))
                            if abs(clamped - 0.50) < 0.015 && !didHapticAtMidpoint {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                didHapticAtMidpoint = true
                            } else if abs(clamped - 0.50) >= 0.03 {
                                didHapticAtMidpoint = false
                            }
                            codePaneRatio = clamped
                        }
                        .onEnded { _ in
                            dragStartRatio = nil
                            didHapticAtMidpoint = false
                        }
                )
                .onTapGesture(count: 2) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onDoubleTapResetRatio()
                }
        }
        .frame(width: 14)
    }

    private var chatMainPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    showModelPopover = true
                } label: {
                    HStack(spacing: 6) {
                        Text(bridge.selectedAccount.badge)
                            .font(.system(.caption2, design: .rounded).bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(bridge.selectedAccount.accentColor.opacity(0.25))
                            .foregroundStyle(bridge.selectedAccount.accentColor)
                            .clipShape(Capsule())

                        Text(bridge.selectedModelID)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(T3Theme.textPrimary)
                            .lineLimit(1)

                        Text("• \(bridge.selectedThinkingLevel.rawValue)")
                            .font(.caption2.bold())
                            .foregroundStyle(T3Theme.accentPurple)

                        Image(systemName: "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(T3Theme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(T3Theme.subtleSurface)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(T3Theme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showModelPopover) {
                    T3ModelPickerPopover(bridge: bridge, agent: agent)
                }

                Spacer()

                if let activeThread = bridge.threads.first(where: { $0.id == bridge.selectedThreadId }), bridge.isConnected {
                    Button {
                        Task {
                            await bridge.organizeThread(activeThread.id, action: activeThread.isSettled ? "unsettle" : "settle")
                        }
                    } label: {
                        Label(activeThread.isSettled ? "Settled" : "Settle", systemImage: activeThread.isSettled ? "checkmark.seal.fill" : "checkmark.seal")
                            .font(.caption2.bold())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(activeThread.isSettled ? T3Theme.accentTeal : T3Theme.accentPurple)
                }

                if modelCatalog.isSyncing || bridge.isSyncing {
                    ProgressView().controlSize(.mini)
                }

                if agent.isRunning {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(T3Theme.elevatedCard)

            Divider().background(T3Theme.border)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if effectiveModeIsPCHost {
                            ForEach(bridge.selectedThreadMessages) { bMsg in
                                syncedMessageBubble(bMsg)
                                    .id(bMsg.id)
                            }
                        } else {
                            ForEach(agent.messages) { msg in
                                chatBubble(msg)
                                    .id(msg.id)
                            }
                        }
                    }
                    .padding(12)
                }
                .background(T3Theme.background)
                .onChange(of: agent.messages.count) { _, _ in
                    if let last = agent.messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .onChange(of: bridge.selectedThreadMessages.count) { _, _ in
                    if let last = bridge.selectedThreadMessages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            Divider().background(T3Theme.border)

            LiveAgentStatusBar(agent: agent)

            // Bottom 1-Tap Account Switcher + PC Host / iPad Direct Status Pill + Composer
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(bridge.accounts) { acc in
                            let isSelected = bridge.selectedAccount.providerInstanceId == acc.providerInstanceId
                            let hasOAuth = bridge.syncedOAuthBadges.contains(acc.badge)
                            Button {
                                agent.activeAccountInstanceID = acc.providerInstanceId
                                Task { await bridge.switchAccount(acc) }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(acc.badge)
                                    if hasOAuth {
                                        Circle()
                                            .fill(T3Theme.accentTeal)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                                .font(.system(.caption2, design: .rounded).bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(isSelected ? acc.accentColor.opacity(0.28) : T3Theme.subtleSurface)
                                .foregroundStyle(isSelected ? acc.accentColor : T3Theme.textSecondary)
                                .overlay(
                                    Capsule().stroke(isSelected ? acc.accentColor : T3Theme.border, lineWidth: 1)
                                )
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 8)

                        // Clear status pill: PC Host vs iPad Direct
                        Button {
                            if bridge.isConnected && bridge.selectedThreadId != nil {
                                usePCBridgeExecution.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(effectiveModeIsPCHost ? T3Theme.accentTeal : T3Theme.accentPurple)
                                    .frame(width: 7, height: 7)
                                Text(effectiveModeIsPCHost ? "PC Host" : "iPad Direct")
                                    .font(.caption2.bold())
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background((effectiveModeIsPCHost ? T3Theme.accentTeal : T3Theme.accentPurple).opacity(0.18))
                            .foregroundStyle(effectiveModeIsPCHost ? T3Theme.accentTeal : T3Theme.accentPurple)
                            .overlay(
                                Capsule().stroke((effectiveModeIsPCHost ? T3Theme.accentTeal : T3Theme.accentPurple).opacity(0.5), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(alignment: .bottom, spacing: 8) {
                    TextField(
                        effectiveModeIsPCHost
                        ? "Wiadomość do wątku PC (\(bridge.selectedAccount.badge))..."
                        : "Polecenie iPad Direct (\(bridge.selectedAccount.badge)) — bez PC...",
                        text: $promptInput,
                        axis: .vertical
                    )
                    .lineLimit(1...5)
                    .padding(8)
                    .background(T3Theme.subtleSurface)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(T3Theme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onSubmit {
                        sendPrompt()
                    }

                    Button {
                        sendPrompt()
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .padding(8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.accentPurple)
                    .disabled(promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
            .background(T3Theme.elevatedCard)
        }
        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sendPrompt() {
        let text = promptInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        promptInput = ""

        if effectiveModeIsPCHost {
            Task {
                let sentToPC = await bridge.sendMessageToActiveThread(text)
                if !sentToPC {
                    runOnIPadDirect(prompt: text)
                }
            }
        } else {
            runOnIPadDirect(prompt: text)
        }
    }

    private func runOnIPadDirect(prompt: String) {
        agent.activeAccountInstanceID = bridge.selectedAccount.providerInstanceId
        agent.selectedThinkingLevel = bridge.selectedThinkingLevel
        agent.selectedModel = bridge.selectedModelID
        if bridge.selectedAccount.driverKind == "codex" {
            agent.selectedProvider = .openai
        } else if bridge.selectedAccount.driverKind == "claudeAgent" {
            agent.selectedProvider = .anthropic
        } else {
            agent.selectedProvider = .gemini
        }
        agent.enqueueAndRun(prompt: prompt, workspace: workspace, catalog: modelCatalog)
    }

    @ViewBuilder
    private func syncedMessageBubble(_ msg: T3SyncedMessage) -> some View {
        let isUser = msg.role.lowercased() == "user"
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(isUser ? "Ty" : "T3 Code (\(bridge.selectedAccount.badge))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isUser ? T3Theme.accentPurple : T3Theme.accentTeal)
                Spacer()
                if let ts = msg.timestamp {
                    Text(String(ts.prefix(19)).replacingOccurrences(of: "T", with: " "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                }
            }
            MarkdownBubbleView(text: msg.content)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isUser ? T3Theme.accentPurple.opacity(0.16) : T3Theme.elevatedCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(T3Theme.border.opacity(0.6), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func chatBubble(_ msg: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(roleLabel(msg))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(roleColor(msg.role))
                Spacer()
                Text(msg.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if msg.role == .tool {
                Text(msg.content)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(T3Theme.textPrimary)
                    .textSelection(.enabled)
            } else {
                MarkdownBubbleView(text: msg.content)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bubbleBackground(msg.role))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(T3Theme.border.opacity(0.5), lineWidth: 1)
        )
    }

    private func roleLabel(_ msg: ChatMessage) -> String {
        switch msg.role {
        case .user: return "Ty"
        case .assistant: return "T3Pad (\(bridge.selectedAccount.badge))"
        case .tool: return "Narzędzie: \(msg.toolName ?? "fs")"
        case .system: return "System"
        }
    }

    private func roleColor(_ role: ChatMessage.Role) -> Color {
        switch role {
        case .user: return T3Theme.accentPurple
        case .assistant: return T3Theme.accentTeal
        case .tool: return .orange
        case .system: return T3Theme.textSecondary
        }
    }

    private func bubbleBackground(_ role: ChatMessage.Role) -> Color {
        switch role {
        case .user: return T3Theme.accentPurple.opacity(0.16)
        case .assistant: return T3Theme.elevatedCard
        case .tool: return Color.orange.opacity(0.12)
        case .system: return T3Theme.subtleSurface
        }
    }
}
