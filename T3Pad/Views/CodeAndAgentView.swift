import SwiftUI

struct CodeAndAgentView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var bridge: T3BridgeSyncService

    @State private var promptInput: String = ""
    @State private var showModelPopover: Bool = false
    @State private var usePCBridgeExecution: Bool = true

    var body: some View {
        HSplitOrAdaptiveLayout {
            // Left: Code Editor
            VStack(spacing: 0) {
                HStack {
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
                        Button("Zamknij podgląd PC") {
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
                } else if workspace.selectedFilePath != nil {
                    TextEditor(text: $workspace.editorText)
                        .font(.system(size: 13.5, design: .monospaced))
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .padding(8)
                        .onChange(of: workspace.editorText) { _, _ in
                            workspace.isDirty = true
                        }
                } else {
                    ContentUnavailableView(
                        "Brak otwartego pliku",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("Wybierz plik projektu lub zleć agentowi utworzenie nowego modułu.")
                    )
                }
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Right: AI Agent Chat & Prompt (PC Bridge + Local Agent)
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

                            Text(bridge.isPaired ? bridge.selectedModelID : agent.selectedModel)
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

                    if let activeThread = bridge.threads.first(where: { $0.id == bridge.selectedThreadId }) {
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
                        ProgressView()
                            .controlSize(.mini)
                    }

                    if agent.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(T3Theme.elevatedCard)

                Divider().background(T3Theme.border)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if bridge.isPaired && bridge.selectedThreadId != nil && usePCBridgeExecution {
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
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: bridge.selectedThreadMessages.count) { _, _ in
                        if let last = bridge.selectedThreadMessages.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider().background(T3Theme.border)

                // 1-Tap Account Switcher Bar + Composer
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(bridge.accounts) { acc in
                                let isSelected = bridge.selectedAccount.providerInstanceId == acc.providerInstanceId
                                Button {
                                    Task { await bridge.switchAccount(acc) }
                                } label: {
                                    Text(acc.badge)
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

                            if bridge.isPaired && bridge.selectedThreadId != nil {
                                Button {
                                    usePCBridgeExecution.toggle()
                                } label: {
                                    Label(usePCBridgeExecution ? "PC Host" : "iPad Local", systemImage: usePCBridgeExecution ? "desktopcomputer" : "ipad")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(T3Theme.subtleSurface)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        TextField(
                            bridge.isPaired && bridge.selectedThreadId != nil && usePCBridgeExecution
                            ? "Wyślij wiadomość do wątku PC (\(bridge.selectedAccount.badge))..."
                            : "Polecenie dla agenta T3 (np. Dodaj wykres w App.tsx)...",
                            text: $promptInput,
                            axis: .vertical
                        )
                        .lineLimit(1...5)
                        .padding(8)
                        .background(T3Theme.subtleSurface)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(T3Theme.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        Button {
                            let text = promptInput
                            promptInput = ""
                            if bridge.isPaired && bridge.selectedThreadId != nil && usePCBridgeExecution {
                                Task { await bridge.sendMessageToActiveThread(text) }
                            } else {
                                agent.selectedThinkingLevel = bridge.selectedThinkingLevel
                                agent.enqueueAndRun(prompt: text, workspace: workspace, catalog: modelCatalog)
                            }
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
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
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
            Text(msg.content)
                .font(.callout)
                .foregroundStyle(T3Theme.textPrimary)
                .textSelection(.enabled)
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
            Text(msg.content)
                .font(msg.role == .tool ? .system(.caption, design: .monospaced) : .callout)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bubbleBackground(msg.role))
        )
    }

    private func roleLabel(_ msg: ChatMessage) -> String {
        switch msg.role {
        case .user: return "Ty"
        case .assistant: return "T3Pad Agent"
        case .tool: return "Narzędzie: \(msg.toolName ?? "fs")"
        case .system: return "System"
        }
    }

    private func roleColor(_ role: ChatMessage.Role) -> Color {
        switch role {
        case .user: return .accentColor
        case .assistant: return .green
        case .tool: return .orange
        case .system: return .secondary
        }
    }

    private func bubbleBackground(_ role: ChatMessage.Role) -> Color {
        switch role {
        case .user: return Color.accentColor.opacity(0.12)
        case .assistant: return Color(.secondarySystemBackground)
        case .tool: return Color.orange.opacity(0.10)
        case .system: return Color(.tertiarySystemBackground)
        }
    }
}

private struct HSplitOrAdaptiveLayout<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ViewBuilder let content: () -> Content

    var body: some View {
        if sizeClass == .compact {
            VStack(spacing: 0) { content() }
        } else {
            HStack(spacing: 0) { content() }
        }
    }
}
