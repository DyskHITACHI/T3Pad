import SwiftUI

struct UsageDashboardView: View {
    @Bindable var bridge: T3BridgeSyncService

    @State private var selectedRange: UsageTimeRange = .days7
    @State private var metricMode: UsageMetricMode = .tokens
    @State private var selectedProviderFilter: String = "all"
    @State private var breakdownTab: UsageBreakdownTab = .model

    private var data: UsageAnalyticsData {
        bridge.usageData ?? Self.placeholderAnalytics
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                filterBar
                headlineAndProvidersSection
                dailyChartSection
                totalsStripSection
                tokensByTypeSection
                if metricMode == .limits {
                    limitsSection
                } else {
                    breakdownTableSection
                }
            }
            .padding(16)
        }
        .background(T3Theme.background)
        .task {
            await bridge.refreshUsage(range: selectedRange, providerFilter: selectedProviderFilter)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Label(data.environment, systemImage: "desktopcomputer")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(T3Theme.elevatedCard)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(T3Theme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Picker("Provider", selection: $selectedProviderFilter) {
                    Text("All providers").tag("all")
                    Text("Antigravity").tag("antigravity")
                    Text("Codex").tag("codex")
                    Text("Claude").tag("claudeAgent")
                }
                .pickerStyle(.menu)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(T3Theme.elevatedCard)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(T3Theme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onChange(of: selectedProviderFilter) { _, _ in
                    Task { await bridge.refreshUsage(range: selectedRange, providerFilter: selectedProviderFilter) }
                }

                HStack(spacing: 4) {
                    ForEach(UsageTimeRange.allCases) { range in
                        Button(range.rawValue) {
                            selectedRange = range
                            Task { await bridge.refreshUsage(range: range, providerFilter: selectedProviderFilter) }
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selectedRange == range ? T3Theme.accentPurple : T3Theme.elevatedCard)
                        .foregroundStyle(selectedRange == range ? .white : T3Theme.textSecondary)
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
                    Task { await bridge.refreshUsage(range: selectedRange, providerFilter: selectedProviderFilter) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .padding(7)
                        .background(T3Theme.elevatedCard)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var headlineAndProvidersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metricMode == .cost
                         ? String(format: "$%.2f", data.headlineCostUsd)
                         : Self.formatTokenCount(data.headlineTotalTokens))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(T3Theme.textPrimary)

                    Text("\(data.sessionCount) sesji • Ostatnie \(selectedRange.rawValue)")
                        .font(.caption)
                        .foregroundStyle(T3Theme.textSecondary)
                }

                Spacer()

                if !bridge.isConnected {
                    Label("Dane lokalne / cache", systemImage: "wifi.slash")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(T3Theme.accentAmber.opacity(0.18))
                        .foregroundStyle(T3Theme.accentAmber)
                        .clipShape(Capsule())
                } else {
                    Label("Live Sync: \(bridge.hostName)", systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(T3Theme.accentTeal.opacity(0.18))
                        .foregroundStyle(T3Theme.accentTeal)
                        .clipShape(Capsule())
                }
            }

            Divider().background(T3Theme.border)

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
                    Text(Self.formatTokenCount(row.tokens))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                        .frame(width: 78, alignment: .trailing)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
                Text("Brak danych z wybranego zakresu dni.")
                    .font(.caption)
                    .foregroundStyle(T3Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 150)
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
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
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

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                metricCard(title: "Processed tokens", value: Self.formatTokenCount(data.totals.processedTokens))
                metricCard(title: "Cached input", value: Self.formatTokenCount(data.totals.cachedInputTokens))
                metricCard(title: "Uncached input", value: Self.formatTokenCount(data.totals.uncachedInputTokens))
                metricCard(title: "Output", value: Self.formatTokenCount(data.totals.outputTokens))
                metricCard(title: "Cache savings ($)", value: String(format: "$%.2f", data.totals.cacheSavingsUsd), accent: T3Theme.accentTeal)
            }
        }
    }

    @ViewBuilder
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
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
                legendDot(color: T3Theme.accentBlue, label: "Input (\(Self.formatTokenCount(data.totals.uncachedInputTokens)))")
                legendDot(color: T3Theme.accentTeal, label: "Cache read (\(Self.formatTokenCount(data.totals.cachedInputTokens)))")
                legendDot(color: T3Theme.accentPurple, label: "Output (\(Self.formatTokenCount(data.totals.outputTokens)))")
            }
            .font(.caption2)
        }
        .padding(14)
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(T3Theme.textSecondary)
        }
    }

    private var limitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Account Limits & Active Sessions")
                .font(.headline)
                .foregroundStyle(T3Theme.textPrimary)

            ForEach(data.limits ?? []) { lim in
                HStack {
                    Text(lim.accountBadge)
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(T3Theme.accentPurple.opacity(0.25))
                        .foregroundStyle(T3Theme.textPrimary)
                        .clipShape(Capsule())
                    Text(lim.displayName)
                        .font(.subheadline)
                        .foregroundStyle(T3Theme.textPrimary)
                    Spacer()
                    Text(lim.status)
                        .font(.caption2)
                        .foregroundStyle(T3Theme.accentTeal)
                    Text(String(format: "%.1f%% okna", lim.sessionSharePercent))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                }
                .padding(10)
                .background(T3Theme.subtleSurface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
                Text("Share (%)").frame(width: 68, alignment: .trailing)
                Text("Tokens").frame(width: 82, alignment: .trailing)
            }
            .font(.caption2.bold())
            .foregroundStyle(T3Theme.textSecondary)
            .padding(.horizontal, 6)

            Divider().background(T3Theme.border)

            ForEach(rows) { row in
                HStack {
                    Text("\(row.rank)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                        .frame(width: 28, alignment: .leading)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(colorForProvider(row.provider))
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

                    Text(Self.formatTokenCount(row.tokens))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                        .frame(width: 82, alignment: .trailing)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
            }
        }
        .padding(14)
        .background(T3Theme.elevatedCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func colorForProvider(_ provider: String) -> Color {
        switch provider.lowercased() {
        case "antigravity": return T3Theme.accentPurple
        case "codex": return T3Theme.accentTeal
        case "claudeagent", "claude": return T3Theme.accentAmber
        default: return T3Theme.accentBlue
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

    static func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000_000 { return String(format: "%.2fB", Double(count) / 1_000_000_000.0) }
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }

    static let placeholderAnalytics = UsageAnalyticsData(
        environment: "Desktop",
        days: 7,
        providerFilter: "all",
        headlineCostUsd: 75.32,
        headlineTotalTokens: 393_559_037,
        sessionCount: 18,
        providers: [
            UsageProviderRow(provider: "antigravity", sessions: 14, costUsd: 61.10, tokens: 342_000_000, sharePercent: 81.1),
            UsageProviderRow(provider: "codex", sessions: 4, costUsd: 14.22, tokens: 51_559_037, sharePercent: 18.9)
        ],
        dailySeries: [
            UsageDailyPoint(day: "2026-12-10", tokens: 48_000_000, costUsd: 9.2, cachedTokens: 34_000_000, outputTokens: 1_200_000),
            UsageDailyPoint(day: "2026-12-12", tokens: 89_000_000, costUsd: 17.8, cachedTokens: 64_000_000, outputTokens: 2_300_000),
            UsageDailyPoint(day: "2026-12-14", tokens: 132_000_000, costUsd: 24.4, cachedTokens: 98_000_000, outputTokens: 3_100_000),
            UsageDailyPoint(day: "2026-12-15", tokens: 124_559_037, costUsd: 23.92, cachedTokens: 91_000_000, outputTokens: 2_900_000)
        ],
        totals: UsageTotals(
            processedTokens: 393_559_037,
            cachedInputTokens: 287_000_000,
            uncachedInputTokens: 97_059_037,
            outputTokens: 9_500_000,
            cacheSavingsUsd: 142.80
        ),
        categoryCostUsd: UsageCategoryCost(input: 41.2, cacheRead: 16.4, output: 17.72),
        breakdownByModel: [
            UsageBreakdownRow(rank: 1, model: "gemini-4-hydrogen", provider: "antigravity", costUsd: 49.40, sharePercent: 65.6, tokens: 281_000_000),
            UsageBreakdownRow(rank: 2, model: "gemini-4-neon", provider: "antigravity", costUsd: 11.70, sharePercent: 15.5, tokens: 61_000_000),
            UsageBreakdownRow(rank: 3, model: "gpt-6-luna", provider: "codex", costUsd: 14.22, sharePercent: 18.9, tokens: 51_559_037)
        ],
        breakdownByDay: [
            UsageBreakdownRow(rank: 1, model: "2026-12-15", provider: "daily", costUsd: 23.92, sharePercent: 31.8, tokens: 124_559_037),
            UsageBreakdownRow(rank: 2, model: "2026-12-14", provider: "daily", costUsd: 24.40, sharePercent: 32.4, tokens: 132_000_000)
        ],
        limits: [
            UsageAccountLimitRow(accountBadge: "AN", providerInstanceId: "antigravity", displayName: "Antigravity #1", status: "Active", sessionSharePercent: 18.0),
            UsageAccountLimitRow(accountBadge: "A2", providerInstanceId: "antigravity_2", displayName: "Antigravity #2", status: "Active", sessionSharePercent: 64.0),
            UsageAccountLimitRow(accountBadge: "CO", providerInstanceId: "codex", displayName: "Codex #1", status: "Active", sessionSharePercent: 22.0)
        ]
    )
}
