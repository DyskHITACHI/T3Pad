import SwiftUI

extension View {
    @ViewBuilder
    func t3LiquidGlassCard(cornerRadius: CGFloat = 14, tint: Color? = nil) -> some View {
        let stroke = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
            )

        if #available(iOS 26.0, *) {
            if let tint {
                self
                    .glassEffect(.regular.tint(tint.opacity(0.22)), in: .rect(cornerRadius: cornerRadius))
                    .overlay(stroke)
            } else {
                self
                    .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                    .overlay(stroke)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(stroke)
        }
    }

    @ViewBuilder
    func t3LiquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        let stroke = Capsule()
            .strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
            )

        if #available(iOS 26.0, *) {
            if let tint {
                if interactive {
                    self
                        .glassEffect(.regular.tint(tint.opacity(0.28)).interactive(), in: Capsule())
                        .overlay(stroke)
                } else {
                    self
                        .glassEffect(.regular.tint(tint.opacity(0.28)), in: Capsule())
                        .overlay(stroke)
                }
            } else if interactive {
                self
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .overlay(stroke)
            } else {
                self
                    .glassEffect(.regular, in: Capsule())
                    .overlay(stroke)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(stroke)
        }
    }
}
