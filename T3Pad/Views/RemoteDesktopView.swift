import SwiftUI
import WebKit

struct RemoteDesktopView: View {
    enum ViewMode: String, CaseIterable, Identifiable {
        case nativeBridge = "Natywny Mostek"
        case noVNCWeb = "noVNC Web"

        var id: String { rawValue }
    }

    enum PointerToolMode: String, CaseIterable, Identifiable {
        case clickAndMove = "Klik / Ruch"
        case dragDrop = "Przeciągnij (Drag)"
        case scrollMode = "Przewijanie"

        var id: String { rawValue }
    }

    @State private var client = RemoteDesktopClient()
    @State private var viewMode: ViewMode = .nativeBridge
    @State private var pointerMode: PointerToolMode = .clickAndMove
    @State private var tokenInput: String = ""
    @State private var keyboardText: String = ""
    @State private var showConnectionSettings: Bool = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastDragAccumulated: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var isDraggingMouse: Bool = false
    @State private var previousScrollTranslation: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(T3Theme.elevatedCard)

            Divider().background(T3Theme.border)

            if viewMode == .nativeBridge {
                nativeDesktopStage
            } else {
                noVNCWebStage
            }

            if viewMode == .nativeBridge {
                Divider().background(T3Theme.border)
                bottomInputAndShortcutBar
            }
        }
        .background(T3Theme.background)
        .task {
            tokenInput = await client.loadSavedToken()
        }
        .sheet(isPresented: $showConnectionSettings) {
            connectionSettingsSheet
        }
    }

    private var topControlBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(client.isConnected ? T3Theme.accentTeal : T3Theme.accentAmber)
                        .frame(width: 9, height: 9)
                    Text("Pulpit PC")
                        .font(.subheadline.bold())
                        .foregroundStyle(T3Theme.textPrimary)
                    Text(client.isConnected ? "\(client.fpsEstimate) fps • \(client.resolutionLabel)" : client.statusMessage)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(T3Theme.textSecondary)
                        .lineLimit(1)
                }

                Picker("Tryb", selection: $viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)

                if viewMode == .nativeBridge {
                    Picker("Gesty", selection: $pointerMode) {
                        ForEach(PointerToolMode.allCases) { pm in
                            Text(pm.rawValue).tag(pm)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 280)

                    if zoomScale > 1.05 {
                        Button("Reset zoom \(String(format: "%.1fx", zoomScale))") {
                            withAnimation(.snappy) {
                                zoomScale = 1.0
                                panOffset = .zero
                                lastPanOffset = .zero
                            }
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                    }
                }

                Button {
                    showConnectionSettings = true
                } label: {
                    Label("Konfiguracja", systemImage: "gearshape.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)

                if client.isConnected {
                    Button("Rozłącz", role: .destructive) {
                        client.disconnect()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task { await client.connect(token: tokenInput) }
                    } label: {
                        Label(client.isConnecting ? "Łączenie…" : "Połącz", systemImage: "bolt.horizontal.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.accentPurple)
                    .disabled(client.isConnecting)
                }
            }
        }
    }

    private var nativeDesktopStage: some View {
        GeometryReader { container in
            ZStack {
                Color.black

                if let image = client.currentFrame {
                    let fitted = fittedImageRect(imageSize: image.size, in: container.size)

                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: fitted.width, height: fitted.height)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .gesture(desktopPointerGesture(fittedRect: fitted, containerSize: container.size))
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    let next = min(4.0, max(1.0, lastDragAccumulated * value))
                                    zoomScale = next
                                    if zoomScale <= 1.01 {
                                        panOffset = .zero
                                        lastPanOffset = .zero
                                    }
                                }
                                .onEnded { _ in
                                    lastDragAccumulated = zoomScale
                                }
                        )
                } else {
                    emptyDesktopPlaceholder
                }
            }
            .clipped()
        }
    }

    private var emptyDesktopPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 46))
                .foregroundStyle(T3Theme.accentPurple)
            Text("Pulpit PC (Natywny Ekran + Sterowanie)")
                .font(.title3.bold())
                .foregroundStyle(T3Theme.textPrimary)
            Text("1. Na PC w PowerShell uruchom jednym poleceniem:\npython scripts/pc_remote_desktop_server.py\n2. Kliknij „Konfiguracja”, wpisz adres LAN/Tailscale oraz token i naciśnij „Połącz”.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(T3Theme.textSecondary)
                .padding(.horizontal, 24)

            if let err = client.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(10)
                    .t3LiquidGlassCard(cornerRadius: 10, tint: .red)
            }

            HStack(spacing: 12) {
                Button("Konfiguracja hosta") {
                    showConnectionSettings = true
                }
                .buttonStyle(.bordered)

                Button("Połącz teraz") {
                    Task { await client.connect(token: tokenInput) }
                }
                .buttonStyle(.borderedProminent)
                .tint(T3Theme.accentPurple)
            }
        }
        .padding(24)
        .t3LiquidGlassCard(cornerRadius: 18)
        .padding(24)
    }

    private var noVNCWebStage: some View {
        let effectiveURLString: String = {
            let trimmed = client.noVNCURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            let host = client.host.trimmingCharacters(in: .whitespacesAndNewlines)
            return "http://\(host.isEmpty ? "192.168.0.131" : host):6080/vnc.html?autoconnect=true&resize=scale"
        }()

        return Group {
            if let url = URL(string: effectiveURLString) {
                RemoteWebViewRepresentable(url: url)
            } else {
                ContentUnavailableView("Nieprawidłowy adres noVNC", systemImage: "safari")
            }
        }
    }

    private var bottomInputAndShortcutBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    shortcutButton("Win", keys: ["win"])
                    shortcutButton("Ctrl+C", keys: ["ctrl", "c"])
                    shortcutButton("Ctrl+V", keys: ["ctrl", "v"])
                    shortcutButton("Alt+Tab", keys: ["alt", "tab"])
                    shortcutButton("Esc", keys: ["esc"])
                    shortcutButton("Tab", keys: ["tab"])
                    shortcutButton("Enter", keys: ["enter"])
                    shortcutButton("Backspace", keys: ["backspace"])
                    shortcutButton("Ctrl+Alt+Del", keys: ["ctrl", "alt", "delete"])

                    Button {
                        client.sendScroll(dx: 0, dy: 420)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .t3LiquidGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        client.sendScroll(dx: 0, dy: -420)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .t3LiquidGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
            }

            HStack(spacing: 8) {
                TextField("Wpisz tekst i wyślij na klawiaturę PC…", text: $keyboardText)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(T3Theme.subtleSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .onSubmit {
                        submitKeyboardText()
                    }

                Button("Wyślij tekst") {
                    submitKeyboardText()
                }
                .buttonStyle(.borderedProminent)
                .tint(T3Theme.accentPurple)
                .disabled(keyboardText.isEmpty || !client.isConnected)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
        .background(T3Theme.elevatedCard)
    }

    private func shortcutButton(_ title: String, keys: [String]) -> some View {
        Button(title) {
            client.sendHotkey(keys)
        }
        .font(.caption2.bold())
        .foregroundStyle(T3Theme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .t3LiquidGlassCapsule(interactive: true)
        .buttonStyle(.plain)
    }

    private func submitKeyboardText() {
        guard !keyboardText.isEmpty else { return }
        client.sendText(keyboardText)
        keyboardText = ""
    }

    private func fittedImageRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        let x = (containerSize.width - w) / 2
        let y = (containerSize.height - h) / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func normalizedPoint(from localPoint: CGPoint, fittedRect: CGRect) -> (Double, Double) {
        let nx = Double(localPoint.x / max(1, fittedRect.width))
        let ny = Double(localPoint.y / max(1, fittedRect.height))
        return (min(1, max(0, nx)), min(1, max(0, ny)))
    }

    private func desktopPointerGesture(fittedRect: CGRect, containerSize: CGSize) -> some Gesture {
        let singleTap = SpatialTapGesture(count: 1)
            .onEnded { value in
                let (nx, ny) = normalizedPoint(from: value.location, fittedRect: fittedRect)
                client.sendClick(x: nx, y: ny, button: "left", count: 1)
            }

        let doubleTap = SpatialTapGesture(count: 2)
            .onEnded { value in
                let (nx, ny) = normalizedPoint(from: value.location, fittedRect: fittedRect)
                client.sendClick(x: nx, y: ny, button: "left", count: 2)
            }

        let longPress = LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                if case .second(true, let drag?) = value {
                    let (nx, ny) = normalizedPoint(from: drag.location, fittedRect: fittedRect)
                    client.sendClick(x: nx, y: ny, button: "right", count: 1)
                }
            }

        let drag = DragGesture(minimumDistance: 4)
            .onChanged { value in
                switch pointerMode {
                case .clickAndMove:
                    if zoomScale > 1.05 {
                        panOffset = CGSize(
                            width: lastPanOffset.width + value.translation.width,
                            height: lastPanOffset.height + value.translation.height
                        )
                    } else {
                        let (nx, ny) = normalizedPoint(from: value.location, fittedRect: fittedRect)
                        client.sendMove(x: nx, y: ny)
                    }
                case .dragDrop:
                    let (nx, ny) = normalizedPoint(from: value.location, fittedRect: fittedRect)
                    if !isDraggingMouse {
                        isDraggingMouse = true
                        let (sx, sy) = normalizedPoint(from: value.startLocation, fittedRect: fittedRect)
                        client.sendMouseDown(x: sx, y: sy, button: "left")
                    }
                    client.sendMove(x: nx, y: ny)
                case .scrollMode:
                    let dy = Double(value.translation.height - previousScrollTranslation.height) * 3.5
                    let dx = Double(value.translation.width - previousScrollTranslation.width) * 2.0
                    previousScrollTranslation = value.translation
                    if abs(dy) > 1 || abs(dx) > 1 {
                        client.sendScroll(dx: dx, dy: dy)
                    }
                }
            }
            .onEnded { value in
                switch pointerMode {
                case .clickAndMove:
                    if zoomScale > 1.05 {
                        lastPanOffset = panOffset
                    }
                case .dragDrop:
                    let (nx, ny) = normalizedPoint(from: value.location, fittedRect: fittedRect)
                    client.sendMouseUp(x: nx, y: ny, button: "left")
                    isDraggingMouse = false
                case .scrollMode:
                    previousScrollTranslation = .zero
                }
            }

        return doubleTap
            .exclusively(before: singleTap)
            .simultaneously(with: longPress)
            .simultaneously(with: drag)
    }

    private var connectionSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("Natywny Mostek Pulpitu PC (Screen Bridge)") {
                    TextField("IP lub Tailscale hosta (np. 192.168.0.131)", text: $client.host)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Port serwera", value: $client.port, format: .number)
                        .keyboardType(.numberPad)
                    SecureField("Token dostępu (z pc_remote_desktop_server.py)", text: $tokenInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Section("Tryb noVNC Web (opcjonalnie)") {
                    TextField("URL noVNC (np. http://192.168.0.131:6080/vnc.html?autoconnect=true)", text: $client.noVNCURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.caption, design: .monospaced))
                }

                Section("Uruchomienie na PC Windows") {
                    Text("python scripts/pc_remote_desktop_server.py --port \(client.port)")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Konfiguracja Pulpit PC")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zamknij") { showConnectionSettings = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Połącz") {
                        showConnectionSettings = false
                        Task { await client.connect(token: tokenInput) }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct RemoteWebViewRepresentable: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}
