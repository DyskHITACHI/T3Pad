import SwiftUI

struct TaskQueueInspectorView: View {
    @Bindable var agent: AgentOrchestrator
    @Bindable var workspace: WorkspaceManager
    let onOpenDiff: () -> Void
    var onCollapse: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kolejka zadań T3")
                        .font(.headline)
                    Text("Checkpoint aktywny (6 GB RAM)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if agent.isRunning {
                    ProgressView(value: agent.backgroundProgressFraction)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                }
                if let onCollapse {
                    Button {
                        onCollapse()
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
            }
            .padding(12)
            .background(T3Theme.elevatedCard)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    statusSummaryStrip

                    if agent.tasks.isEmpty {
                        Text("Brak zadań w kolejce. Wyślij polecenie w panelu Kod & AI.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 20)
                    } else {
                        ForEach(agent.tasks) { task in
                            taskCard(task)
                        }
                    }
                }
                .padding(12)
            }
        }
        .background(Color(.systemGroupedBackground))
    }

    private var statusSummaryStrip: some View {
        let counts = Dictionary(grouping: agent.tasks, by: \.status).mapValues(\.count)
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            badgeCell(status: .queued, count: counts[.queued] ?? 0, color: .secondary)
            badgeCell(status: .inProgress, count: counts[.inProgress] ?? 0, color: .blue)
            badgeCell(status: .diffReady, count: counts[.diffReady] ?? 0, color: .orange)
            badgeCell(status: .completed, count: counts[.completed] ?? 0, color: .green)
        }
    }

    private func badgeCell(status: AgentTaskStatus, count: Int, color: Color) -> some View {
        HStack {
            Image(systemName: status.systemImage)
                .foregroundStyle(color)
            Text(status.polishTitle)
                .font(.caption2.weight(.medium))
            Spacer()
            Text("\(count)")
                .font(.caption.monospacedDigit().weight(.bold))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    @ViewBuilder
    private func taskCard(_ task: AgentTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(task.status.polishTitle, systemImage: task.status.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor(task.status))
                Spacer()
                Text(task.provider.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(task.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)

            Text(task.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(4)

            if !task.toolCalls.isEmpty {
                Text("Narzędzia: \(task.toolCalls.count) wywołań")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            if task.status == .diffReady {
                HStack {
                    Button("Pokaż diff (\(task.diffs.count))") {
                        onOpenDiff()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Zakończ") {
                        agent.markTaskCompleted(task.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemBackground)))
    }

    private func statusColor(_ status: AgentTaskStatus) -> Color {
        switch status {
        case .queued: return .secondary
        case .inProgress: return .blue
        case .diffReady: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
}
