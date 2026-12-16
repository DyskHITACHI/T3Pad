import SwiftUI

struct UsageDashboardView: View {
    @Bindable var bridge: T3BridgeSyncService

    var body: some View {
        UsageView(bridge: bridge)
    }

    static func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000_000 { return String(format: "%.2fB", Double(count) / 1_000_000_000.0) }
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}
