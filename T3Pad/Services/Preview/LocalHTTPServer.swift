import Foundation
import Network
import Observation

struct PreviewServerSnapshot: Sendable {
    let projectRoot: URL?
    let revision: Int
    let mode: String
    let entry: String?
    let sourceFiles: [String]
}

@Observable
@MainActor
final class LocalHTTPServer {
    private(set) var port: UInt16 = 8080
    private(set) var isRunning: Bool = false
    private(set) var lastError: String?

    private var listener: NWListener?
    private let stateBox = ServerStateBox()

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)/__t3pad_harness.html")!
    }

    func updateSnapshot(from workspace: WorkspaceManager) {
        let manifest = workspace.detectPreviewManifest()
        let snapshot = PreviewServerSnapshot(
            projectRoot: workspace.activeProjectRoot,
            revision: workspace.workspaceRevision,
            mode: manifest.mode,
            entry: manifest.entry,
            sourceFiles: manifest.sourceFiles
        )
        stateBox.setSnapshot(snapshot)
    }

    func start(preferredPort: UInt16 = 8080) {
        guard listener == nil else { return }
        startListener(port: preferredPort, allowFallback: true)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func startListener(port candidatePort: UInt16, allowFallback: Bool) {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort = NWEndpoint.Port(rawValue: candidatePort) ?? .any
            let newListener = try NWListener(using: params, on: nwPort)

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.port = self.listener?.port?.rawValue ?? candidatePort
                        self.isRunning = true
                        self.lastError = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.listener?.cancel()
                        self.listener = nil
                        if allowFallback && candidatePort == 8080 {
                            self.startListener(port: 0, allowFallback: false)
                        } else {
                            self.lastError = error.localizedDescription
                        }
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            let box = stateBox
            newListener.newConnectionHandler = { connection in
                Self.handleConnection(connection, stateBox: box)
            }

            listener = newListener
            newListener.start(queue: DispatchQueue(label: "com.t3pad.httpserver", qos: .userInitiated))
        } catch {
            lastError = error.localizedDescription
        }
    }

    private nonisolated static func handleConnection(_ connection: NWConnection, stateBox: ServerStateBox) {
        connection.start(queue: DispatchQueue(label: "com.t3pad.httpconn", qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
            guard error == nil, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let rawPath = parts.count >= 2 ? String(parts[1]) : "/"
            let cleanPath = rawPath.components(separatedBy: "?").first ?? "/"

            let response = buildResponse(for: cleanPath, stateBox: stateBox)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private nonisolated static func buildResponse(for requestPath: String, stateBox: ServerStateBox) -> Data {
        let snapshot = stateBox.getSnapshot()

        if requestPath == "/" || requestPath == "/__t3pad_harness.html" {
            if let url = Bundle.main.url(forResource: "preview-harness", withExtension: "html"),
               let data = try? Data(contentsOf: url) {
                return httpOK(data: data, mimeType: "text/html; charset=utf-8")
            }
            return httpError(code: 404, message: "Missing preview-harness.html")
        }

        if requestPath == "/__t3pad_esbuild/browser.min.js" {
            if let url = Bundle.main.url(forResource: "browser.min", withExtension: "js", subdirectory: "esbuild")
                ?? Bundle.main.url(forResource: "browser.min", withExtension: "js"),
               let data = try? Data(contentsOf: url) {
                return httpOK(data: data, mimeType: "application/javascript; charset=utf-8")
            }
            return httpError(code: 404, message: "Local esbuild browser.min.js not bundled")
        }

        if requestPath == "/__t3pad_esbuild/esbuild.wasm" {
            if let url = Bundle.main.url(forResource: "esbuild", withExtension: "wasm", subdirectory: "esbuild")
                ?? Bundle.main.url(forResource: "esbuild", withExtension: "wasm"),
               let data = try? Data(contentsOf: url) {
                return httpOK(data: data, mimeType: "application/wasm")
            }
            return httpError(code: 404, message: "Local esbuild.wasm not bundled")
        }

        if requestPath == "/__t3pad_revision" {
            return httpOK(data: Data("\(snapshot.revision)".utf8), mimeType: "text/plain; charset=utf-8")
        }

        if requestPath == "/__t3pad_manifest.json" {
            let payload: [String: Any] = [
                "revision": snapshot.revision,
                "mode": snapshot.mode,
                "entry": snapshot.entry ?? NSNull(),
                "sourceFiles": snapshot.sourceFiles
            ]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
            return httpOK(data: data, mimeType: "application/json; charset=utf-8")
        }

        guard let root = snapshot.projectRoot else {
            return httpError(code: 404, message: "No active workspace")
        }

        let decoded = requestPath.removingPercentEncoding ?? requestPath
        let relPath = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fileURL = root.appendingPathComponent(relPath).standardizedFileURL
        let rootCanonical = root.standardizedFileURL.resolvingSymlinksInPath().path
        let targetCanonical = fileURL.resolvingSymlinksInPath().path

        guard targetCanonical.hasPrefix(rootCanonical + "/") || targetCanonical == rootCanonical else {
            return httpError(code: 403, message: "Forbidden")
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetCanonical, isDirectory: &isDir), !isDir.boolValue,
              let fileData = try? Data(contentsOf: fileURL) else {
            return httpError(code: 404, message: "Not found")
        }

        return httpOK(data: fileData, mimeType: mimeType(for: fileURL.pathExtension.lowercased()))
    }

    private nonisolated static func httpOK(data: Data, mimeType: String) -> Data {
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: \(mimeType)",
            "Content-Length: \(data.count)",
            "Access-Control-Allow-Origin: *",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var result = Data(headers.utf8)
        result.append(data)
        return result
    }

    private nonisolated static func httpError(code: Int, message: String) -> Data {
        let body = Data(message.utf8)
        let headers = [
            "HTTP/1.1 \(code) Error",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var result = Data(headers.utf8)
        result.append(body)
        return result
    }

    private nonisolated static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "ts", "tsx", "jsx": return "text/plain; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "wasm": return "application/wasm"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        default: return "application/octet-stream"
        }
    }
}

private final class ServerStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot = PreviewServerSnapshot(
        projectRoot: nil,
        revision: 0,
        mode: "html",
        entry: nil,
        sourceFiles: []
    )

    func setSnapshot(_ newValue: PreviewServerSnapshot) {
        lock.withLock {
            snapshot = newValue
        }
    }

    func getSnapshot() -> PreviewServerSnapshot {
        lock.withLock {
            snapshot
        }
    }
}
