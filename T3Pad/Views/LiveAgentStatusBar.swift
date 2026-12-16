import SwiftUI

struct LiveAgentStatusBar: View {
    @Bindable var agent: AgentOrchestrator
    @State private var isExpanded: Bool = false

    private var shouldShow: Bool {
        agent.isRunning || agent.lastCompletedSummary != nil
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 8) {
                if agent.isRunning {
                    activeBar
                } else if let summary = agent.lastCompletedSummary {
                    completedPill(summary: summary)
                }

                if isExpanded && !agent.stepHistory.isEmpty {
                    expandedStepsList
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .onChange(of: agent.isRunning) { oldVal, newVal in
                if oldVal && !newVal {
                    withAnimation(.snappy(duration: 0.25)) {
                        isExpanded = false
                    }
                }
            }
        }
    }

    private var activeBar: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date
            let elapsed = agent.elapsedActiveSeconds(at: now)
            let formattedTime = CompletionNotificationService.formatDuration(elapsed)
            let stepCount = max(1, agent.stepHistory.count)

            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(agent.isPaused ? T3Theme.accentAmber : T3Theme.accentTeal)
                                .frame(width: 9, height: 9)
                            if !agent.isPaused {
                                Circle()
                                    .stroke(T3Theme.accentTeal.opacity(0.45), lineWidth: 3)
                                    .frame(width: 15, height: 15)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.liveStatusText.isEmpty ? "Przetwarzanie…" : agent.liveStatusText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(T3Theme.textPrimary)
                                .lineLimit(1)

                            Text("\(agent.isPaused ? "Wstrzymano" : "Aktywny") • \(formattedTime) • Krok \(stepCount)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(T3Theme.textSecondary)
                        }

                        Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                            .font(.caption2.bold())
                            .foregroundStyle(T3Theme.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button {
                    agent.togglePause()
                } label: {
                    Label(agent.isPaused ? "Wznów" : "Pauza", systemImage: agent.isPaused ? "play.fill" : "pause.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(agent.isPaused ? T3Theme.accentTeal : T3Theme.accentAmber)
                        .t3LiquidGlassCapsule(tint: agent.isPaused ? T3Theme.accentTeal : T3Theme.accentAmber, interactive: true)
                }
                .buttonStyle(.plain)

                Button {
                    agent.stopCurrentTask()
                } label: {
                    Label("Zakończ", systemImage: "stop.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(.red)
                        .t3LiquidGlassCapsule(tint: .red, interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .t3LiquidGlassCard(cornerRadius: 14, tint: agent.isPaused ? T3Theme.accentAmber : T3Theme.accentPurple)
        }
    }

    private func completedPill(summary: String) -> some View {
        let iconName: String = if agent.lastCompletedWasStopped {
            "stop.circle.fill"
        } else if agent.lastCompletedSucceeded {
            "checkmark.circle.fill"
        } else {
            "exclamationmark.triangle.fill"
        }

        let tintColor: Color = if agent.lastCompletedWasStopped {
            T3Theme.accentAmber
        } else if agent.lastCompletedSucceeded {
            T3Theme.accentTeal
        } else {
            .red
        }

        return HStack(spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.25)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: iconName)
                        .foregroundStyle(tintColor)
                        .font(.caption)
                    Text(summary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(T3Theme.textPrimary)
                        .lineLimit(1)
                    if !agent.stepHistory.isEmpty {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.bold())
                            .foregroundStyle(T3Theme.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    agent.lastCompletedSummary = nil
                    isExpanded = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.bold())
                    .foregroundStyle(T3Theme.textSecondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .t3LiquidGlassCapsule(tint: tintColor)
    }

    private var expandedStepsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    ForEach(agent.stepHistory) { step in
                        HStack(spacing: 8) {
                            if step.isActive {
                                ProgressView()
                                    .controlSize(.mini)
                                    .frame(width: 14, height: 14)
                            } else if step.succeeded == false {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(T3Theme.accentTeal)
                                    .frame(width: 14, height: 14)
                            }

                            Text("#\(step.stepNumber)")
                                .font(.system(.caption2, design: .monospaced).bold())
                                .foregroundStyle(T3Theme.textSecondary)
                                .frame(width: 24, alignment: .leading)

                            Text(step.title)
                                .font(.caption2)
                                .foregroundStyle(T3Theme.textPrimary)
                                .lineLimit(1)

                            Spacer()

                            let dur = step.durationSeconds(at: context.date)
                            Text(CompletionNotificationService.formatDuration(dur))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(T3Theme.textSecondary)
                        }
                    }
                }
            }
            .padding(10)
        }
        .frame(maxHeight: 150)
        .t3LiquidGlassCard(cornerRadius: 12)
    }
}
