import SwiftUI

struct T3ModelPickerPopover: View {
    @Bindable var bridge: T3BridgeSyncService
    @Bindable var agent: AgentOrchestrator
    @Environment(\.dismiss) private var dismiss

    @State private var searchQuery: String = ""
    @State private var railFilter: RailFilter = .all

    enum RailFilter: Hashable {
        case favorites
        case all
        case account(String) // providerInstanceId
    }

    private var filteredModels: [T3RosterModel] {
        let base: [T3RosterModel]
        switch railFilter {
        case .favorites:
            base = bridge.rosterModels.filter { bridge.isFavorite($0.id) || $0.isFavorite }
        case .all:
            base = bridge.rosterModels
        case .account(let instanceId):
            if let acc = bridge.accounts.first(where: { $0.providerInstanceId == instanceId }) {
                base = bridge.rosterModels.filter { $0.driverKind == acc.driverKind }
            } else {
                base = bridge.rosterModels
            }
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) ||
            $0.id.localizedCaseInsensitiveContains(trimmed) ||
            $0.driverKind.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left Provider / Account Rail
            VStack(spacing: 8) {
                railButton(
                    isSelected: railFilter == .favorites,
                    accent: T3Theme.accentAmber,
                    label: "★",
                    subtitle: "Ulub."
                ) {
                    railFilter = .favorites
                }

                railButton(
                    isSelected: railFilter == .all,
                    accent: T3Theme.accentPurple,
                    label: "ALL",
                    subtitle: "Wszyst."
                ) {
                    railFilter = .all
                }

                Divider()
                    .background(T3Theme.border)
                    .padding(.horizontal, 8)

                ForEach(bridge.accounts) { acc in
                    let isActive = railFilter == .account(acc.providerInstanceId)
                    railButton(
                        isSelected: isActive,
                        accent: acc.accentColor,
                        label: acc.badge,
                        subtitle: acc.isActive ? "On" : "Off"
                    ) {
                        railFilter = .account(acc.providerInstanceId)
                        Task { await bridge.switchAccount(acc) }
                    }
                }

                Spacer()
            }
            .padding(.vertical, 12)
            .frame(width: 78)
            .background(T3Theme.background)

            Rectangle()
                .fill(T3Theme.border)
                .frame(width: 1)

            // Center Search + Model Roster
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(T3Theme.textSecondary)
                    TextField("Search models...", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .foregroundStyle(T3Theme.textPrimary)
                        .autocorrectionDisabled()
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(T3Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(T3Theme.subtleSurface)

                Rectangle()
                    .fill(T3Theme.border)
                    .frame(height: 1)

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(filteredModels.enumerated()), id: \.element.id) { index, model in
                            modelRow(model: model, index: index)
                        }
                    }
                    .padding(8)
                }
            }
            .frame(minWidth: 280, maxWidth: .infinity)
            .background(T3Theme.elevatedCard)

            Rectangle()
                .fill(T3Theme.border)
                .frame(width: 1)

            // Right Thinking Level Column
            VStack(alignment: .leading, spacing: 10) {
                Text("Thinking Level")
                    .font(.caption.bold())
                    .foregroundStyle(T3Theme.textSecondary)
                    .textCase(.uppercase)

                ForEach(ThinkingLevel.allCases) { level in
                    let isSelected = bridge.selectedThinkingLevel == level
                    Button {
                        agent.selectedThinkingLevel = level
                        Task { await bridge.setThinkingLevel(level) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(level.rawValue)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(T3Theme.textPrimary)
                                Text(thinkingHint(level))
                                    .font(.caption2)
                                    .foregroundStyle(T3Theme.textSecondary)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(T3Theme.accentPurple)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? T3Theme.accentPurple.opacity(0.22) : T3Theme.subtleSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isSelected ? T3Theme.accentPurple : T3Theme.border.opacity(0.6), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Divider().background(T3Theme.border)

                HStack {
                    Text("Konto:")
                        .font(.caption2)
                        .foregroundStyle(T3Theme.textSecondary)
                    Spacer()
                    Text(bridge.selectedAccount.badge)
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(bridge.selectedAccount.accentColor.opacity(0.25))
                        .foregroundStyle(bridge.selectedAccount.accentColor)
                        .clipShape(Capsule())
                }
            }
            .padding(12)
            .frame(width: 175)
            .background(T3Theme.background)
        }
        .frame(minWidth: 560, minHeight: 420)
        .background(T3Theme.elevatedCard)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func railButton(isSelected: Bool, accent: Color, label: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isSelected ? accent : .clear)
                    .frame(width: 3, height: 30)

                VStack(spacing: 2) {
                    Text(label)
                        .font(.system(.caption, design: .rounded).bold())
                        .foregroundStyle(isSelected ? accent : T3Theme.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(T3Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? accent.opacity(0.16) : .clear)
                )
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func modelRow(model: T3RosterModel, index: Int) -> some View {
        let isSelected = bridge.selectedModelID == model.id
        Button {
            agent.selectedModel = model.id
            if model.driverKind == "codex" {
                agent.selectedProvider = .openai
            } else if model.driverKind == "claudeAgent" {
                agent.selectedProvider = .anthropic
            } else {
                agent.selectedProvider = .gemini
            }
            Task {
                await bridge.selectModel(model, thinking: bridge.selectedThinkingLevel)
            }
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Button {
                    bridge.toggleFavorite(model.id)
                } label: {
                    Image(systemName: bridge.isFavorite(model.id) ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(bridge.isFavorite(model.id) ? T3Theme.accentAmber : T3Theme.textSecondary)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(T3Theme.textPrimary)
                    Text(model.id)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                }

                Spacer()

                if index < 9 {
                    Text("⌘\(index + 1)")
                        .font(.system(.caption2, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(T3Theme.background)
                        .foregroundStyle(T3Theme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(T3Theme.accentPurple)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? T3Theme.accentPurple.opacity(0.20) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? T3Theme.accentPurple.opacity(0.7) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func thinkingHint(_ level: ThinkingLevel) -> String {
        switch level {
        case .low: return "Szybka odpowiedź"
        case .medium: return "Zbalansowane"
        case .high: return "Głęboka analiza"
        case .extra: return "Maksymalny budżet"
        }
    }
}
