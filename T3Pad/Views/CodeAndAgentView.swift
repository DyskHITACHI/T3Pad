import SwiftUI

struct CodeAndAgentView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator

    @State private var promptInput: String = ""

    var body: some View {
        HSplitOrAdaptiveLayout {
            // Left: Code Editor
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "doc.plaintext")
                        .foregroundStyle(.secondary)
                    Text(workspace.selectedFilePath ?? "Wybierz plik z listy po lewej")
                        .font(.system(.subheadline, design: .monospaced))
                        .lineLimit(1)
                    if workspace.isDirty {
                        Text("• niezapisane")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if workspace.selectedFilePath != nil {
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
                .background(.bar)

                Divider()

                if let err = workspace.editorError {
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

            // Right: AI Agent Chat & Prompt
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Picker("Dostawca AI", selection: Binding(
                        get: { agent.selectedProvider },
                        set: { agent.selectProvider($0, catalog: modelCatalog) }
                    )) {
                        ForEach(AIProvider.allCases) { p in
                            Text(p.shortName).tag(p)
                        }
                    }
                    .pickerStyle(.menu)

                    Picker("Model", selection: $agent.selectedModel) {
                        ForEach(modelCatalog.availableModels(for: agent.selectedProvider), id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .pickerStyle(.menu)

                    Spacer()

                    if modelCatalog.isSyncing {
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
                .background(.bar)

                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(agent.messages) { msg in
                                chatBubble(msg)
                                    .id(msg.id)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: agent.messages.count) { _, _ in
                        if let last = agent.messages.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()

                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Polecenie dla agenta T3 (np. Dodaj wykres w App.tsx)...", text: $promptInput, axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        let text = promptInput
                        promptInput = ""
                        agent.enqueueAndRun(prompt: text, workspace: workspace, catalog: modelCatalog)
                    } label: {
                        Image(systemName: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(10)
                .background(.bar)
            }
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        }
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
