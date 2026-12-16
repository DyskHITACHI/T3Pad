import SwiftUI

struct UsageView: View {
    @Bindable var bridge: T3BridgeSyncService
    @State private var usageStore = TokenUsageStore.shared

    @State private var selectedScope: UsageEnvironmentScope = .combinedAndLimits
    @State private var selectedRange: UsageTimeRange = .days7
    @State private var metricMode: UsageMetricMode = .tokens
    @State private var selectedProviderFilter: String = "all"
    @State private var breakdownTab: UsageBreakdownTab = .model

    private var data: UsageAnalyticsData {
        usageStore.analytics(
            for: selectedScope,
            range: selectedRange,
            providerFilter: selectedProviderFilter,
            accounts: bridge.accounts,
            pcFallbackHostName: bridge.hostName
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                environmentScopeSwitcher
                filterBar
                headlineAndProvidersSection
                dailyChartSection
                totalsStripSection
                tokensByTypeSection

                if selectedScope == .combinedAndLimits || metricMode == .limits {
                    limitsSection
                }

                if metricMode != .limits {
                    breakdownTableSection
                }
            }
            .padding(16)
        }
        .background(T3Theme.background)
        .task {
            await usageStore.refreshAll(bridge: bridge, range: selectedRange, providerFilter: selectedProviderFilter)
        }
    }

    private var environmentScopeSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(UsageEnvironmentScope.allCases) { scope in
                let isSelected = selectedScope == scope
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        selectedScope = scope
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: scope.systemImage)
                            .font(.caption.bold())
                        Text(scope.rawValue)
                            .font(.caption.bold())
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 10)
                    .foregroundStyle(isSelected ? .white : T3Theme.textSecondary)
                    .t3LiquidGlassCapsule(tint: isSelected ? T3Theme.accentPurple : nil, interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Label(data.environment, systemImage: selectedScope.systemImage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .t3LiquidGlassCapsule()

                Picker("Provider", selection: $selectedProviderFilter) {
                    Text("All providers").tag("all")
                    Text("Antigravity").tag("antigravity")
                    Text("Codex").tag("codex")
                    Text("Claude").tag("claudeAgent")
                }
                .pickerStyle(.menu)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .t3LiquidGlassCard(cornerRadius: 8)
                .onChange(of: selectedProviderFilter) { _, _ in
                    Task {
                        await usageStore.refreshAll(bridge: bridge, range: selectedRange, providerFilter: selectedProviderFilter)
                    }
                }

                HStack(spacing: 4) {
                    ForEach(UsageTimeRange.allCases) { range in
                        Button(range.rawValue) {
                            selectedRange = range
                            Task {
                                await usageStore.refreshAll(bridge: bridge, range: range, providerFilter: selectedProviderFilter)
                            }
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(selectedRange == range ? .white : T3Theme.textSecondary)
                        .background(selectedRange == range ? T3Theme.accentPurple : T3Theme.elevatedCard)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }

                Picker("Metric", selection: $metricMode) {
                    ForEach(UsageMetricMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                Button {
                    Task {
                        await usageStore.refreshAll(bridge: bridge, range: selectedRange, providerFilter: selectedProviderFilter)
                    }
                } label: {
                    if usageStore.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(7)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .padding(7)
                    }
                }
                .t3LiquidGlassCard(cornerRadius: 8)
                .buttonStyle(.plain)
                .disabled(usageStore.isSyncing)
            }
        }
    }

    private var headlineAndProvidersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metricMode == .cost
                         ? String(format: "$%.2f", data.headlineCostUsd)
                         : UsageDashboardView.formatTokenCount(data.headlineTotalTokens))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(T3Theme.textPrimary)

                    Text("\(data.sessionCount) sesji • \(selectedRange.rawValue) • \(selectedScope.rawValue)")
                        .font(.caption)
                        .foregroundStyle(T3Theme.textSecondary)
                }

                Spacer()

                syncStatusPill
            }

            Divider().background(T3Theme.border)

            if data.providers.isEmpty {
                Text(selectedScope == .ipadDirect
                     ? "Brak zarejestrowanych zapytań iPad Direct w tym okresie — wyślij zadanie z trybu iPad Direct, aby zobaczyć dokładne zużycie tokenów."
                     : "Brak danych z wybranego zakresu. Odśwież lub połącz z mostkiem PC / GitHub Gist.")
                    .font(.caption)
                    .foregroundStyle(T3Theme.textSecondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(data.providers) { row in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(colorForProvider(row.provider))
                            .frame(width: 10, height: 10)
                        Text(displayProviderName(row.provider))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(T3Theme.textPrimary)
                        Text("\(row.sessions) sesji")
                            .font(.caption)
                            .foregroundStyle(T3Theme.textSecondary)
                        Spacer()
                        Text(String(format: "%.1f%%", row.sharePercent))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(T3Theme.textSecondary)
                        Text(String(format: "$%.2f", row.costUsd))
                            .font(.system(.subheadline, design: .monospaced).bold())
                            .foregroundStyle(T3Theme.textPrimary)
                            .frame(width: 72, alignment: .trailing)
                        Text(UsageDashboardView.formatTokenCount(row.tokens))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(T3Theme.textSecondary)
                            .frame(width: 78, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .t3LiquidGlassCard(cornerRadius: 14)
    }

    private var syncStatusPill: some View {
        let isLive = bridge.isConnected && selectedScope != .ipadDirect
        let icon = isLive ? "checkmark.circle.fill" : (selectedScope == .ipadDirect ? "ipad" : "icloud.fill")
        let label = selectedScope == .ipadDirect
            ? "Lokalnie na iPadzie"
            : (isLive ? "Live PC: \(bridge.hostName)" : usageStore.lastCloudSyncMessage)
        let color = isLive ? T3Theme.accentTeal : (selectedScope == .ipadDirect ? T3Theme.accentPurple : T3Theme.accentBlue)

        return Label(label, systemImage: icon)
            .font(.caption2.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(color)
            .t3LiquidGlassCapsule(tint: color)
    }

    private var dailyChartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(metricMode == .cost ? "Daily cost (USD)" : "Daily processed tokens")
                    .font(.headline)
                    .foregroundStyle(T3Theme.textPrimary)
                Spacer()
                HStack(spacing: 12) {
                    Label("Processed / Cost", systemImage: "circle.fill")
                        .font(.caption2)
                        .foregroundStyle(T3Theme.accentPurple)
                    Label("Cached / Output", systemImage: "circle.fill")
                        .font(.caption2)
                        .foregroundStyle(T3Theme.accentTeal)
                }
            }

            let points = data.dailySeries
            if points.isEmpty {
                Text("Brak danych dziennych w wybranym zakresie.")
                    .font(.caption)
                    .foregroundStyle(T3Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                Canvas { context, size in
                    let primaryValues = points.map { metricMode == .cost ? $0.costUsd : Double($0.tokens) }
                    let secondaryValues = points.map { metricMode == .cost ? Double($0.outputTokens) * 0.00001 : Double($0.cachedTokens) }
                    let maxVal = max(primaryValues.max() ?? 1, secondaryValues.max() ?? 1, 1)

                    drawAreaCurve(context: context, size: size, values: primaryValues, maxVal: maxVal, strokeColor: T3Theme.accentPurple)
                    drawAreaCurve(context: context, size: size, values: secondaryValues, maxVal: maxVal, strokeColor: T3Theme.accentTeal)
                }
                .frame(height: 170)

                HStack {
                    Text(points.first?.day ?? "")
                    Spacer()
                    if points.count > 2 {
                        Text(points[points.count / 2].day)
                        Spacer()
                    }
                    Text(points.last?.day ?? "")
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(T3Theme.textSecondary)
            }
        }
        .padding(14)
        .t3LiquidGlassCard(cornerRadius: 14)
    }

    private func drawAreaCurve(context: GraphicsContext, size: CGSize, values: [Double], maxVal: Double, strokeColor: Color) {
        guard !values.isEmpty else { return }
        let stepX = values.count > 1 ? size.width / CGFloat(values.count - 1) : size.width
        var linePath = Path()
        for (idx, val) in values.enumerated() {
            let x = values.count > 1 ? CGFloat(idx) * stepX : size.width / 2
            let y = size.height - (CGFloat(val / maxVal) * (size.height - 16)) - 8
            if idx == 0 {
                linePath.move(to: CGPoint(x: x, y: y))
            } else {
                let prevX = CGFloat(idx - 1) * stepX
                let prevY = size.height - (CGFloat(values[idx - 1] / maxVal) * (size.height - 16)) - 8
                let midX = (prevX + x) / 2
                linePath.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: midX, y: prevY), control2: CGPoint(x: midX, y: y))
            }
        }

        var fillPath = linePath
        fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
        fillPath.addLine(to: CGPoint(x: 0, y: size.height))
        fillPath.closeSubpath()

        context.fill(
            fillPath,
            with: .linearGradient(
                Gradient(colors: [strokeColor.opacity(0.32), strokeColor.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
        context.stroke(linePath, with: .color(strokeColor), lineWidth: 2)
    }

    private var totalsStripSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Totals")
                .font(.caption.bold())
                .foregroundStyle(T3Theme.textSecondary)
                .textCase(.uppercase)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                metricCard(title: "Processed tokens", value: UsageDashboardView.formatTokenCount(data.totals.processedTokens))
                metricCard(title: "Cached input", value: UsageDashboardView.formatTokenCount(data.totals.cachedInputTokens))
                metricCard(title: "Uncached input", value: UsageDashboardView.formatTokenCount(data.totals.uncachedInputTokens))
                metricCard(title: "Output", value: UsageDashboardView.formatTokenCount(data.totals.outputTokens))
                metricCard(title: "Cache savings ($)", value: String(format: "$%.2f", data.totals.cacheSavingsUsd), accent: T3Theme.accentTeal)
            }
        }
    }

    private func metricCard(title: String, value: String, accent: Color = T3Theme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(T3Theme.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(.system(.title3, design: .rounded).bold())
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .t3LiquidGlassCard(cornerRadius: 12)
    }

    private var tokensByTypeSection: some View {
        let total = max(1, data.totals.uncachedInputTokens + data.totals.cachedInputTokens + data.totals.outputTokens)
        let inputFrac = CGFloat(data.totals.uncachedInputTokens) / CGFloat(total)
        let cacheFrac = CGFloat(data.totals.cachedInputTokens) / CGFloat(total)
        let outFrac = CGFloat(data.totals.outputTokens) / CGFloat(total)

        return VStack(alignment: .leading, spacing: 8) {
            Text("Tokens by type")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(T3Theme.textPrimary)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    Rectangle().fill(T3Theme.accentBlue).frame(width: max(4, geo.size.width * inputFrac))
                    Rectangle().fill(T3Theme.accentTeal).frame(width: max(4, geo.size.width * cacheFrac))
                    Rectangle().fill(T3Theme.accentPurple).frame(width: max(4, geo.size.width * outFrac))
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)

            HStack(spacing: 16) {
                legendDot(color: T3Theme.accentBlue, label: "Input (\(UsageDashboardView.formatTokenCount(data.totals.uncachedInputTokens)))")
                legendDot(color: T3Theme.accentTeal, label: "Cache read (\(UsageDashboardView.formatTokenCount(data.totals.cachedInputTokens)))")
                legendDot(color: T3Theme.accentPurple, label: "Output (\(UsageDashboardView.formatTokenCount(data.totals.outputTokens)))")
            }
            .font(.caption2)
        }
        .padding(14)
        .t3LiquidGlassCard(cornerRadius: 14)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(T3Theme.textSecondary)
        }
    }

    private var limitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Limity kont i dostępne zapasy (AN / A2 / A3 / CO / C2 / Claude)")
                    .font(.headline)
                    .foregroundStyle(T3Theme.textPrimary)
                Spacer()
                Button {
                    Task {
                        await usageStore.refreshAll(bridge: bridge, range: selectedRange, providerFilter: selectedProviderFilter)
                    }
                } label: {
                    Label("Sprawdź konta", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2.bold())
                }
                .buttonStyle(.bordered)
            }

            ForEach(data.limits ?? []) { lim in
                let remaining = max(0, min(100, 100.0 - lim.sessionSharePercent))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(lim.accountBadge)
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(colorForBadge(lim.accountBadge).opacity(0.24))
                            .foregroundStyle(colorForBadge(lim.accountBadge))
                            .clipShape(Capsule())

                        Text(lim.displayName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(T3Theme.textPrimary)

                        Spacer()

                        Text(lim.status)
                            .font(.caption2.bold())
                            .foregroundStyle(T3Theme.accentTeal)

                        Text(String(format: "Zapas: %.1f%%", remaining))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(T3Theme.textSecondary)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(T3Theme.subtleSurface)
                            Capsule()
                                .fill(colorForBadge(lim.accountBadge))
                                .frame(width: geo.size.width * CGFloat(remaining / 100.0))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(10)
                .background(T3Theme.subtleSurface.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .t3LiquidGlassCard(cornerRadius: 14)
    }

    private var breakdownTableSection: some View {
        let rows = breakdownTab == .model ? data.breakdownByModel : data.breakdownByDay
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Breakdown")
                    .font(.headline)
                    .foregroundStyle(T3Theme.textPrimary)
                Spacer()
                Picker("Breakdown", selection: $breakdownTab) {
                    ForEach(UsageBreakdownTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            HStack {
                Text("#").frame(width: 28, alignment: .leading)
                Text(breakdownTab == .model ? "Model" : "Day").frame(maxWidth: .infinity, alignment: .leading)
                Text("Cost").frame(width: 72, alignment: .trailing)
                Text("Share").frame(width: 68, alignment: .trailing)
                Text("Tokens").frame(width: 82, alignment: .trailing)
            }
            .font(.caption2.bold())
            .foregroundStyle(T3Theme.textSecondary)
            .padding(.horizontal, 6)

            Divider().background(T3Theme.border)

            if rows.isEmpty {
                Text("Brak wpisów do wyświetlenia.")
                    .font(.caption)
                    .foregroundStyle(T3Theme.textSecondary)
                    .padding(8)
            } else {
                ForEach(rows) { row in
                    let accent = colorForProvider(row.provider)
                    VStack(spacing: 4) {
                        HStack {
                            Text("\(row.rank)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(T3Theme.textSecondary)
                                .frame(width: 28, alignment: .leading)

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 8, height: 8)
                                Text(row.model)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(T3Theme.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text(String(format: "$%.2f", row.costUsd))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(T3Theme.textPrimary)
                                .frame(width: 72, alignment: .trailing)

                            Text(String(format: "%.1f%%", row.sharePercent))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(T3Theme.textSecondary)
                                .frame(width: 68, alignment: .trailing)

                            Text(UsageDashboardView.formatTokenCount(row.tokens))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(T3Theme.textSecondary)
                                .frame(width: 82, alignment: .trailing)
                        }

                        // Colored share underline matching desktop t3code
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(T3Theme.border.opacity(0.35))
                                Rectangle()
                                    .fill(accent)
                                    .frame(width: max(4, geo.size.width * CGFloat(min(100, row.sharePercent) / 100.0)))
                            }
                        }
                        .frame(height: 2)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                }
            }
        }
        .padding(14)
        .t3LiquidGlassCard(cornerRadius: 14)
    }

    private func colorForProvider(_ provider: String) -> Color {
        switch provider.lowercased() {
        case "antigravity": return T3Theme.accentPurple
        case "codex": return T3Theme.accentTeal
        case "claudeagent", "claude": return T3Theme.accentAmber
        default: return T3Theme.accentBlue
        }
    }

    private func colorForBadge(_ badge: String) -> Color {
        switch badge {
        case "AN": return T3Theme.accentBlue
        case "A2": return T3Theme.accentPurple
        case "A3": return Color(red: 0.925, green: 0.286, blue: 0.600)
        case "CO": return Color(red: 0.063, green: 0.725, blue: 0.506)
        case "C2": return T3Theme.accentTeal
        default: return T3Theme.accentAmber
        }
    }

    private func displayProviderName(_ provider: String) -> String {
        switch provider.lowercased() {
        case "antigravity": return "Antigravity"
        case "codex": return "Codex"
        case "claudeagent": return "Claude"
        default: return provider
        }
    }
}
