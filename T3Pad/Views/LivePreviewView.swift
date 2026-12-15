import SwiftUI

struct LivePreviewView: View {
    enum ViewportPreset: String, CaseIterable, Identifiable {
        case full = "iPad"
        case mobile = "Telefon (390px)"
        case desktop = "Desktop (1280px)"

        var id: String { rawValue }
    }

    @Bindable var workspace: WorkspaceManager
    @Bindable var localServer: LocalHTTPServer
    @Binding var consoleLogs: [PreviewConsoleEntry]
    @Binding var reloadToken: Int

    @State private var preset: ViewportPreset = .full
    @State private var showConsole: Bool = true
    @State private var pageTitle: String = "Podgląd Live"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(localServer.isRunning ? .green : .orange)
                    .frame(width: 9, height: 9)

                Text("http://127.0.0.1:\(localServer.port)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text("• \(pageTitle)")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)

                Spacer()

                Picker("Rozmiar", selection: $preset) {
                    ForEach(ViewportPreset.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)

                Button {
                    showConsole.toggle()
                } label: {
                    Label("Konsola (\(consoleLogs.count))", systemImage: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    localServer.updateSnapshot(from: workspace)
                    reloadToken &+= 1
                } label: {
                    Label("Odśwież", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            GeometryReader { geo in
                HStack {
                    Spacer(minLength: 0)
                    T3PadWebView(
                        url: localServer.baseURL,
                        reloadToken: reloadToken,
                        onConsoleLog: { entry in
                            consoleLogs.append(entry)
                            if consoleLogs.count > 120 {
                                consoleLogs.removeFirst(consoleLogs.count - 120)
                            }
                        },
                        onPageTitleChange: { title in
                            pageTitle = title
                        }
                    )
                    .frame(width: frameWidth(containerWidth: geo.size.width))
                    .clipShape(RoundedRectangle(cornerRadius: preset == .full ? 0 : 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: preset == .full ? 0 : 14)
                            .stroke(Color.secondary.opacity(preset == .full ? 0 : 0.3), lineWidth: 1)
                    )
                    Spacer(minLength: 0)
                }
                .background(Color(.systemGroupedBackground))
            }

            if showConsole {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Konsola WKWebView / esbuild-wasm")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button("Wyczyść") {
                            consoleLogs.removeAll()
                        }
                        .font(.caption)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.bar)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(consoleLogs) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("[\(entry.level.uppercased())]")
                                        .font(.system(size: 11, design: .monospaced).weight(.bold))
                                        .foregroundStyle(color(for: entry.level))
                                    Text(entry.message)
                                        .font(.system(size: 11, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 120)
                    .background(Color(.secondarySystemBackground))
                }
            }
        }
    }

    private func frameWidth(containerWidth: CGFloat) -> CGFloat {
        switch preset {
        case .full: return containerWidth
        case .mobile: return min(390, containerWidth)
        case .desktop: return min(1280, containerWidth)
        }
    }

    private func color(for level: String) -> Color {
        switch level {
        case "error": return .red
        case "warn": return .orange
        default: return .secondary
        }
    }
}
