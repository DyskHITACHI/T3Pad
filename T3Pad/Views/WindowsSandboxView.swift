import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum V86Preset: String, CaseIterable, Identifiable, Sendable {
    case kolibriOS = "KolibriOS"
    case freeDOS = "FreeDOS"
    case windows9x = "Windows 95 / 98"
    case customImage = "Własny (.img / .iso)"

    var id: String { rawValue }

    var downloadImageURL: String? {
        switch self {
        case .kolibriOS: return "https://copy.sh/v86/images/kolibri.img"
        case .freeDOS: return "https://copy.sh/v86/images/freedos722.img"
        case .windows9x, .customImage: return nil
        }
    }

    var localFilename: String? {
        switch self {
        case .kolibriOS: return "kolibri.img"
        case .freeDOS: return "freedos722.img"
        case .windows9x: return "windows95.img"
        case .customImage: return nil
        }
    }

    var isCDROM: Bool { false }
    var recommendedMemoryMB: Int {
        switch self {
        case .freeDOS: return 64
        case .kolibriOS: return 128
        case .windows9x: return 256
        case .customImage: return 256
        }
    }
}

actor V86AssetStore {
    static let shared = V86AssetStore()

    nonisolated static let scheme = "t3v86"

    private let coreAssets: [(filename: String, url: String)] = [
        ("libv86.js", "https://copy.sh/v86/build/libv86.js"),
        ("v86.wasm", "https://copy.sh/v86/build/v86.wasm"),
        ("seabios.bin", "https://copy.sh/v86/bios/seabios.bin"),
        ("vgabios.bin", "https://copy.sh/v86/bios/vgabios.bin")
    ]

    nonisolated static var rootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("v86", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static var imagesDirectory: URL {
        let dir = rootDirectory.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static var sharedExchangeDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("V86Exchange", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func hasCoreEngineCached() -> Bool {
        coreAssets.allSatisfy { asset in
            let url = Self.rootDirectory.appendingPathComponent(asset.filename)
            return FileManager.default.fileExists(atPath: url.path)
        }
    }

    func listCachedImages() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: Self.imagesDirectory, includingPropertiesForKeys: nil)) ?? []
        return items
            .map(\.lastPathComponent)
            .filter { $0.lowercased().hasSuffix(".img") || $0.lowercased().hasSuffix(".iso") }
            .sorted()
    }

    func ensureCoreAssetsCached(onStatus: @escaping @Sendable (String) -> Void) async throws {
        _ = Self.rootDirectory
        _ = Self.imagesDirectory
        _ = Self.sharedExchangeDirectory

        for asset in coreAssets {
            let dest = Self.rootDirectory.appendingPathComponent(asset.filename)
            if FileManager.default.fileExists(atPath: dest.path) {
                continue
            }
            onStatus("Pobieranie \(asset.filename) do pamięci offline…")
            guard let srcURL = URL(string: asset.url) else { continue }
            var req = URLRequest(url: srcURL)
            req.timeoutInterval = 90
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            try data.write(to: dest, options: .atomic)
        }
    }

    func ensurePresetImageCached(_ preset: V86Preset, onStatus: @escaping @Sendable (String) -> Void) async throws -> String? {
        guard let filename = preset.localFilename else { return nil }
        let dest = Self.imagesDirectory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: dest.path) {
            return filename
        }
        guard let remoteURL = preset.downloadImageURL, let url = URL(string: remoteURL) else {
            return nil
        }
        onStatus("Pobieranie obrazu \(filename) do trybu offline…")
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        try data.write(to: dest, options: .atomic)
        return filename
    }

    func importDiskImage(from securityURL: URL) throws -> String {
        let accessed = securityURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { securityURL.stopAccessingSecurityScopedResource() }
        }
        let filename = securityURL.lastPathComponent
        let dest = Self.imagesDirectory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: securityURL, to: dest)
        return filename
    }

    func buildBootHTML(imageFilename: String?, memoryMB: Int) -> String {
        let memBytes = max(32, min(512, memoryMB)) * 1024 * 1024
        let isISO = (imageFilename ?? "").lowercased().hasSuffix(".iso")
        let isFloppy = (imageFilename ?? "").lowercased().contains("kolibri") || (imageFilename ?? "").lowercased().contains("freedos")
        let bootConfigLine: String
        if let img = imageFilename, !img.isEmpty {
            let safePath = "t3v86://localhost/images/\(img.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? img)"
            if isISO {
                bootConfigLine = "cdrom: { url: \"\(safePath)\" },"
            } else if isFloppy {
                bootConfigLine = "fda: { url: \"\(safePath)\" },"
            } else {
                bootConfigLine = "hda: { url: \"\(safePath)\" },"
            }
        } else {
            bootConfigLine = ""
        }

        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
          <style>
            html, body { margin:0; padding:0; background:#09090d; color:#e6e6f0; font-family:-apple-system,monospace; height:100%; overflow:hidden; display:flex; flex-direction:column; align-items:center; justify-content:center; }
            #screen_container { width:100%; height:100%; display:flex; align-items:center; justify-content:center; }
            #screen_container canvas { max-width:100%; max-height:100%; image-rendering:pixelated; }
            #screen_container div { white-space:pre; font:14px/16px monospace; color:#d8e8ff; }
          </style>
          <script src="t3v86://localhost/libv86.js"></script>
        </head>
        <body>
          <div id="screen_container">
            <div>Ładowanie maszyny x86 offline (v86)...</div>
            <canvas style="display:none"></canvas>
          </div>
          <script>
            (function() {
              try {
                window.emulator = new V86({
                  wasm_path: "t3v86://localhost/v86.wasm",
                  memory_size: \(memBytes),
                  vga_memory_size: 8 * 1024 * 1024,
                  screen_container: document.getElementById("screen_container"),
                  bios: { url: "t3v86://localhost/seabios.bin" },
                  vga_bios: { url: "t3v86://localhost/vgabios.bin" },
                  \(bootConfigLine)
                  autostart: true
                });
              } catch (e) {
                document.getElementById("screen_container").innerText = "Błąd v86: " + e;
              }
            })();
          </script>
        </body>
        </html>
        """
    }
}

private final class V86SchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let cleanPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetURL: URL
        if cleanPath.hasPrefix("images/") {
            let file = String(cleanPath.dropFirst("images/".count))
            targetURL = V86AssetStore.imagesDirectory.appendingPathComponent(file)
        } else {
            targetURL = V86AssetStore.rootDirectory.appendingPathComponent(cleanPath)
        }

        guard FileManager.default.fileExists(atPath: targetURL.path),
              let data = try? Data(contentsOf: targetURL, options: [.mappedIfSafe]) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let ext = targetURL.pathExtension.lowercased()
        let mime: String = switch ext {
        case "wasm": "application/wasm"
        case "js": "application/javascript"
        case "html": "text/html"
        default: "application/octet-stream"
        }

        let response = URLResponse(
            url: url,
            mimeType: mime,
            expectedContentLength: data.count,
            textEncodingName: ext == "js" || ext == "html" ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

struct WindowsSandboxView: View {
    enum SandboxSubTab: String, CaseIterable, Identifiable {
        case localV86 = "v86 Offline (WASM)"
        case noVNCVM = "Windows VM (noVNC)"

        var id: String { rawValue }
    }

    @State private var subTab: SandboxSubTab = .localV86
    @State private var selectedPreset: V86Preset = .kolibriOS
    @State private var selectedMemoryMB: Int = 128
    @State private var cachedImages: [String] = []
    @State private var selectedImageName: String? = "kolibri.img"
    @State private var coreReady: Bool = false
    @State private var isPreparingAssets: Bool = false
    @State private var statusText: String = "Gotowy do uruchomienia lokalnej emulacji x86"
    @State private var errorMessage: String?
    @State private var bootToken: Int = 0
    @State private var htmlToLoad: String = ""
    @State private var showDiskImporter: Bool = false
    @State private var isFullscreen: Bool = false
    @State private var noVNCURL: String = UserDefaults.standard.string(forKey: "t3pad.windows.novncURL") ?? "http://192.168.0.131:6080/vnc.html?autoconnect=true&resize=scale"
    @State private var pendingJSCommand: String?

    private let memoryOptions = [64, 128, 256, 384, 512]

    var body: some View {
        VStack(spacing: 0) {
            if !isFullscreen {
                topControlToolbar
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(T3Theme.elevatedCard)

                Divider().background(T3Theme.border)
            }

            if subTab == .localV86 {
                localEmulatorStage
                Divider().background(T3Theme.border)
                x86SpecialKeysBar
            } else {
                noVNCFallbackStage
            }
        }
        .background(T3Theme.background)
        .task {
            coreReady = await V86AssetStore.shared.hasCoreEngineCached()
            cachedImages = await V86AssetStore.shared.listCachedImages()
            if selectedImageName == nil, let first = cachedImages.first {
                selectedImageName = first
            }
        }
        .fileImporter(
            isPresented: $showDiskImporter,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                Task {
                    do {
                        let imported = try await V86AssetStore.shared.importDiskImage(from: first)
                        cachedImages = await V86AssetStore.shared.listCachedImages()
                        selectedPreset = .customImage
                        selectedImageName = imported
                        statusText = "Zaimportowano obraz dysku: \(imported)"
                        errorMessage = nil
                    } catch {
                        errorMessage = "Błąd importu obrazu: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private var topControlToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Label("Windows / x86", systemImage: "macwindow")
                    .font(.subheadline.bold())
                    .foregroundStyle(T3Theme.textPrimary)

                Picker("Tryb", selection: $subTab) {
                    ForEach(SandboxSubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)

                if subTab == .localV86 {
                    Picker("System", selection: $selectedPreset) {
                        ForEach(V86Preset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: selectedPreset) { _, newVal in
                        selectedMemoryMB = newVal.recommendedMemoryMB
                        if let name = newVal.localFilename, cachedImages.contains(name) {
                            selectedImageName = name
                        }
                    }

                    if !cachedImages.isEmpty {
                        Picker("Obraz", selection: $selectedImageName) {
                            Text("Domyślny presetu").tag(Optional<String>.none)
                            ForEach(cachedImages, id: \.self) { img in
                                Text(img).tag(Optional(img))
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    Picker("RAM", selection: $selectedMemoryMB) {
                        ForEach(memoryOptions, id: \.self) { mb in
                            Text("\(mb) MB").tag(mb)
                        }
                    }
                    .pickerStyle(.menu)

                    Button {
                        showDiskImporter = true
                    } label: {
                        Label("Importuj .img/.iso", systemImage: "externaldrive.badge.plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await prepareAndBootVM() }
                    } label: {
                        Label(isPreparingAssets ? "Przygotowanie…" : "Uruchom VM", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.accentPurple)
                    .disabled(isPreparingAssets)
                }

                Button {
                    withAnimation(.snappy) { isFullscreen.toggle() }
                } label: {
                    Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var localEmulatorStage: some View {
        ZStack(alignment: .topTrailing) {
            if !htmlToLoad.isEmpty {
                V86WebViewRepresentable(
                    html: htmlToLoad,
                    bootToken: bootToken,
                    pendingJS: $pendingJSCommand
                )
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 46))
                        .foregroundStyle(T3Theme.accentBlue)
                    Text("Lokalny Sandbox x86 (v86 WebAssembly)")
                        .font(.title3.bold())
                        .foregroundStyle(T3Theme.textPrimary)
                    Text("Działa w 100% lokalnie na iPadzie. Przy pierwszym uruchomieniu pobiera lekki silnik `v86` (`libv86.js`, `v86.wasm`, BIOS) do `Application Support/v86` i zapamiętuje go do pracy offline.\n\nFoldery wymiany plików znajdziesz w aplikacji Pliki -> T3Pad -> V86Exchange.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(T3Theme.textSecondary)
                        .padding(.horizontal, 24)

                    HStack(spacing: 10) {
                        Label(coreReady ? "Silnik v86 w cache (Offline Ready)" : "Wymaga jednorazowego pobrania ~4 MB", systemImage: coreReady ? "checkmark.seal.fill" : "icloud.and.arrow.down")
                            .font(.caption2.bold())
                            .foregroundStyle(coreReady ? T3Theme.accentTeal : T3Theme.accentAmber)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    } else {
                        Text(statusText)
                            .font(.caption2)
                            .foregroundStyle(T3Theme.textSecondary)
                    }

                    Button {
                        Task { await prepareAndBootVM() }
                    } label: {
                        Label(isPreparingAssets ? "Pobieranie plików…" : "Uruchom \(selectedPreset.rawValue) (\(selectedMemoryMB) MB RAM)", systemImage: "power")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.accentPurple)
                    .disabled(isPreparingAssets)
                }
                .padding(24)
                .t3LiquidGlassCard(cornerRadius: 18)
                .padding(24)
            }

            if isFullscreen {
                Button {
                    withAnimation(.snappy) { isFullscreen = false }
                } label: {
                    Label("Zakończ pełny ekran", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .t3LiquidGlassCapsule(interactive: true)
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var x86SpecialKeysBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                keyPill("Ctrl+Alt+Del", scancodes: [0x1D, 0x38, 0x53, 0xD3, 0xB8, 0x9D])
                keyPill("Win", scancodes: [0xE0, 0x5B, 0xE0, 0xDB])
                keyPill("Esc", scancodes: [0x01, 0x81])
                keyPill("Tab", scancodes: [0x0F, 0x8F])
                keyPill("Enter", scancodes: [0x1C, 0x9C])
                keyPill("Alt+Tab", scancodes: [0x38, 0x0F, 0x8F, 0xB8])
                ForEach(1...12, id: \.self) { fn in
                    let makeCode = fn <= 10 ? (0x3A + fn) : (fn == 11 ? 0x57 : 0x58)
                    keyPill("F\(fn)", scancodes: [makeCode, makeCode | 0x80])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(T3Theme.elevatedCard)
    }

    private func keyPill(_ label: String, scancodes: [Int]) -> some View {
        Button(label) {
            let list = scancodes.map(String.init).joined(separator: ",")
            pendingJSCommand = "if (window.emulator) { window.emulator.keyboard_send_scancodes([\(list)]); }"
        }
        .font(.caption2.bold())
        .foregroundStyle(T3Theme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .t3LiquidGlassCapsule(interactive: true)
        .buttonStyle(.plain)
    }

    private var noVNCFallbackStage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Adres VM noVNC (np. http://192.168.0.131:6080/vnc.html?autoconnect=true)", text: $noVNCURL)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.system(.caption, design: .monospaced))
                    .onChange(of: noVNCURL) { _, newVal in
                        UserDefaults.standard.set(newVal, forKey: "t3pad.windows.novncURL")
                    }
            }
            .padding(10)
            .background(T3Theme.elevatedCard)

            if let url = URL(string: noVNCURL.trimmingCharacters(in: .whitespacesAndNewlines)) {
                V86SimpleWebView(url: url)
            } else {
                ContentUnavailableView("Podaj poprawny URL noVNC", systemImage: "macwindow")
            }
        }
    }

    private func prepareAndBootVM() async {
        isPreparingAssets = true
        errorMessage = nil
        defer { isPreparingAssets = false }

        do {
            try await V86AssetStore.shared.ensureCoreAssetsCached { msg in
                Task { @MainActor in
                    statusText = msg
                }
            }
            coreReady = true

            var bootImage: String? = selectedImageName
            if selectedPreset != .customImage, let presetFile = selectedPreset.localFilename {
                let exists = await V86AssetStore.shared.listCachedImages().contains(presetFile)
                if !exists, selectedPreset.downloadImageURL != nil {
                    bootImage = try await V86AssetStore.shared.ensurePresetImageCached(selectedPreset) { msg in
                        Task { @MainActor in
                            statusText = msg
                        }
                    }
                } else if exists {
                    bootImage = presetFile
                }
            }
            cachedImages = await V86AssetStore.shared.listCachedImages()

            if (selectedPreset == .windows9x || selectedPreset == .customImage) && (bootImage == nil || !cachedImages.contains(bootImage ?? "")) {
                errorMessage = "Zaimportuj lokalny obraz .img / .iso dla \(selectedPreset.rawValue) przyciskiem „Importuj .img/.iso”."
                return
            }

            statusText = "Uruchamianie maszyny v86 (\(selectedMemoryMB) MB)…"
            htmlToLoad = await V86AssetStore.shared.buildBootHTML(imageFilename: bootImage, memoryMB: selectedMemoryMB)
            bootToken &+= 1
        } catch {
            errorMessage = "Nie udało się pobrać plików v86 offline: \(error.localizedDescription)"
        }
    }
}

private struct V86WebViewRepresentable: UIViewRepresentable {
    let html: String
    let bootToken: Int
    @Binding var pendingJS: String?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(V86SchemeHandler(), forURLScheme: V86AssetStore.scheme)
        cfg.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.backgroundColor = .black
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastBootToken != bootToken {
            context.coordinator.lastBootToken = bootToken
            uiView.loadHTMLString(html, baseURL: URL(string: "\(V86AssetStore.scheme)://localhost/"))
        }
        if let js = pendingJS {
            uiView.evaluateJavaScript(js)
            DispatchQueue.main.async {
                pendingJS = nil
            }
        }
    }

    final class Coordinator {
        var lastBootToken: Int = -1
    }
}

private struct V86SimpleWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}
