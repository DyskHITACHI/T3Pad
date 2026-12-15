import SwiftUI

struct DiffReviewView: View {
    @Bindable var workspace: WorkspaceManager
    let onOpenGitHubPush: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Przegląd zmian lokalnych (Unified Diff)")
                        .font(.headline)
                    Text("Zmienione pliki: \(workspace.stagedDiffs.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await workspace.recomputeGitDiffs() }
                } label: {
                    Label("Przelicz diff", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)

                Button {
                    onOpenGitHubPush()
                } label: {
                    Label("Commit & Push na GitHub", systemImage: "arrow.up.doc")
                }
                .buttonStyle(.borderedProminent)
                .disabled(workspace.stagedDiffs.isEmpty)
            }
            .padding(12)
            .background(.bar)

            Divider()

            if workspace.stagedDiffs.isEmpty {
                ContentUnavailableView(
                    "Brak niezatwierdzonych zmian",
                    systemImage: "checkmark.seal",
                    description: Text("Zmodyfikuj plik w edytorze lub uruchom zadanie agenta AI, aby zobaczyć różnice linii.")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(workspace.stagedDiffs) { diff in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(diff.relativePath)
                                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    Spacer()
                                    Text("+\(diff.additions)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.green)
                                    Text("-\(diff.deletions)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.red)
                                }

                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(diff.unifiedDiff.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .font(.system(size: 12, design: .monospaced))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 1)
                                            .background(backgroundColor(forDiffLine: line))
                                            .foregroundStyle(textColor(forDiffLine: line))
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                                )
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemBackground))
                            )
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func backgroundColor(forDiffLine line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return Color.green.opacity(0.16)
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return Color.red.opacity(0.16)
        }
        if line.hasPrefix("@@") {
            return Color.accentColor.opacity(0.12)
        }
        return .clear
    }

    private func textColor(forDiffLine line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return .green
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return .red
        }
        if line.hasPrefix("@@") {
            return .accentColor
        }
        return .primary
    }
}
