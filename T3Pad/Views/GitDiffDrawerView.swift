import SwiftUI

struct GitDiffDrawerView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var bridge: T3BridgeSyncService
    @Environment(\.dismiss) private var dismiss

    @State private var showRemotePC: Bool = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !bridge.remoteChangedFiles.isEmpty || !workspace.stagedDiffs.isEmpty {
                    Picker("Źródło Diff", selection: $showRemotePC) {
                        Text("PC Bridge (\(bridge.hostName))").tag(true)
                        Text("Lokalny iPad (\(workspace.stagedDiffs.count))").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(12)
                }

                if showRemotePC && bridge.isPaired {
                    remoteDiffSection
                } else {
                    localDiffSection
                }
            }
            .background(T3Theme.background)
            .navigationTitle("Git Diff & Zmienione pliki")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Zamknij") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if let pid = bridge.selectedProjectId {
                            Task { await bridge.loadRemoteDiff(projectId: pid) }
                        }
                    } label: {
                        Label("Odśwież", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var remoteDiffSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !bridge.remoteChangedFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Zmienione pliki (\(bridge.remoteChangedFiles.count))")
                            .font(.caption.bold())
                            .foregroundStyle(T3Theme.textSecondary)

                        ForEach(bridge.remoteChangedFiles, id: \.self) { file in
                            Label(file, systemImage: "doc.badge.gearshape")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(T3Theme.textPrimary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(T3Theme.elevatedCard)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                let diffLines = bridge.remoteDiff.components(separatedBy: .newlines)
                if bridge.remoteDiff.isEmpty {
                    ContentUnavailableView(
                        "Brak niezatwierdzonych zmian na PC",
                        systemImage: "checkmark.seal",
                        description: Text("Repozytorium na komputerze \(bridge.hostName) jest czyste lub projekt nie jest repozytorium Git.")
                    )
                    .padding(.top, 40)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(diffLines.prefix(500).enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(diffLineColor(line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1)
                                .background(diffLineBackground(line))
                        }
                    }
                    .padding(8)
                    .background(T3Theme.elevatedCard)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(T3Theme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
        }
    }

    private var localDiffSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if workspace.stagedDiffs.isEmpty {
                    ContentUnavailableView(
                        "Brak lokalnych diffów na iPadzie",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("Gdy agent T3Pad zmodyfikuje pliki projektu, zobaczysz tutaj dokładny podgląd zmian.")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(workspace.stagedDiffs) { diff in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(diff.relativePath)
                                .font(.system(.subheadline, design: .monospaced).bold())
                                .foregroundStyle(T3Theme.textPrimary)
                            ForEach(Array(diff.unifiedDiff.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(diffLineColor(line))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(diffLineBackground(line))
                            }
                        }
                        .padding(10)
                        .background(T3Theme.elevatedCard)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T3Theme.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(14)
        }
    }

    private func diffLineColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Color.green }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return Color.red }
        if line.hasPrefix("@@") { return T3Theme.accentPurple }
        return T3Theme.textPrimary
    }

    private func diffLineBackground(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Color.green.opacity(0.12) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return Color.red.opacity(0.12) }
        return .clear
    }
}
