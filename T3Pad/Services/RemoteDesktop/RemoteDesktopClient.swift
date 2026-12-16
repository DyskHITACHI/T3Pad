import Foundation
import Observation
import UIKit

@Observable
@MainActor
final class RemoteDesktopClient {
    static let hostDefaultsKey = "t3pad.rdp.host"
    static let portDefaultsKey = "t3pad.rdp.port"
    static let noVNCURLDefaultsKey = "t3pad.rdp.novncURL"
    static let tokenKeychainKey = "t3pad.key.rdp_token"

    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: Self.hostDefaultsKey) }
    }
    var port: Int {
        didSet { UserDefaults.standard.set(port, forKey: Self.portDefaultsKey) }
    }
    var noVNCURL: String {
        didSet { UserDefaults.standard.set(noVNCURL, forKey: Self.noVNCURLDefaultsKey) }
    }

    var isConnected: Bool = false
    var isConnecting: Bool = false
    var connectionModeLabel: String = "Rozłączono"
    var statusMessage: String = "Gotowy do połączenia z PC"
    var lastError: String?
    var currentFrame: UIImage?
    var fpsEstimate: Int = 0
    var resolutionLabel: String = "—"

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var session: URLSession
    private var framesCountInWindow: Int = 0
    private var fpsWindowStart: Date = Date()
    private var activeToken: String = ""

    init() {
        self.host = UserDefaults.standard.string(forKey: Self.hostDefaultsKey) ?? "192.168.0.131"
        let savedPort = UserDefaults.standard.integer(forKey: Self.portDefaultsKey)
        self.port = savedPort > 0 ? savedPort : 8790
        self.noVNCURL = UserDefaults.standard.string(forKey: Self.noVNCURLDefaultsKey) ?? ""

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    func loadSavedToken() async -> String {
        await KeychainStore.shared.loadSecret(for: Self.tokenKeychainKey) ?? ""
    }

    func saveToken(_ token: String) async {
        try? await KeychainStore.shared.saveSecret(token, for: Self.tokenKeychainKey)
    }

    func connect(token overrideToken: String? = nil) async {
        disconnect()

        let cleanedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedHost.isEmpty else {
            lastError = "Podaj adres IP lub nazwę Tailscale hosta PC."
            statusMessage = "Brak adresu hosta"
            return
        }

        let resolvedToken: String
        if let overrideToken, !overrideToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedToken = overrideToken.trimmingCharacters(in: .whitespacesAndNewlines)
            await saveToken(resolvedToken)
        } else {
            resolvedToken = await loadSavedToken()
        }
        activeToken = resolvedToken

        isConnecting = true
        lastError = nil
        statusMessage = "Łączenie z \(cleanedHost):\(port)…"

        let encodedTok = resolvedToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let wsURL = URL(string: "ws://\(cleanedHost):\(port)/ws?token=\(encodedTok)&fps=14&q=75") {
            let task = session.webSocketTask(with: wsURL)
            webSocketTask = task
            task.resume()
            isConnected = true
            isConnecting = false
            connectionModeLabel = "WebSocket Live"
            statusMessage = "Połączono z \(cleanedHost):\(port)"
            startReceiveLoop(task: task)
        } else {
            isConnecting = false
            lastError = "Nieprawidłowy adres URL WebSocket."
        }
    }

    func disconnect() {
        receiveTask?.cancel()
        receiveTask = nil
        pollingTask?.cancel()
        pollingTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isConnected = false
        isConnecting = false
        connectionModeLabel = "Rozłączono"
        statusMessage = "Rozłączono"
    }

    // MARK: - Normalized Control Events

    func sendClick(x: Double, y: Double, button: String = "left", count: Int = 1) {
        sendControlPayload(["type": "click", "x": clamp01(x), "y": clamp01(y), "button": button, "count": count])
    }

    func sendMove(x: Double, y: Double) {
        sendControlPayload(["type": "move", "x": clamp01(x), "y": clamp01(y)])
    }

    func sendMouseDown(x: Double, y: Double, button: String = "left") {
        sendControlPayload(["type": "mousedown", "x": clamp01(x), "y": clamp01(y), "button": button])
    }

    func sendMouseUp(x: Double, y: Double, button: String = "left") {
        sendControlPayload(["type": "mouseup", "x": clamp01(x), "y": clamp01(y), "button": button])
    }

    func sendScroll(dx: Double, dy: Double) {
        sendControlPayload(["type": "scroll", "dx": dx, "dy": dy])
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        sendControlPayload(["type": "text", "text": text])
    }

    func sendHotkey(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        sendControlPayload(["type": "hotkey", "keys": keys])
    }

    private func sendControlPayload(_ obj: [String: Any]) {
        guard isConnected,
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else {
            return
        }

        if let ws = webSocketTask, ws.state == .running {
            ws.send(.string(text)) { _ in }
        } else {
            let hostCopy = host.trimmingCharacters(in: .whitespacesAndNewlines)
            let portCopy = port
            let tokCopy = activeToken
            Task { [weak self] in
                guard let self,
                      let url = URL(string: "http://\(hostCopy):\(portCopy)/control") else { return }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !tokCopy.isEmpty {
                    req.setValue("Bearer \(tokCopy)", forHTTPHeaderField: "Authorization")
                }
                req.httpBody = data
                _ = try? await self.session.data(for: req)
            }
        }
    }

    // MARK: - Loops

    private func startReceiveLoop(task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { break }
                    switch message {
                    case .data(let data):
                        self.handleIncomingFrameData(data)
                    case .string(let jsonStr):
                        if let jData = jsonStr.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: jData) as? [String: Any],
                           let b64 = obj["frame"] as? String,
                           let raw = Data(base64Encoded: b64) {
                            self.handleIncomingFrameData(raw)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self, !Task.isCancelled else { break }
                    // Fallback to HTTP snapshot polling if WebSocket handshake dropped
                    self.startHTTPPollingFallback()
                    break
                }
            }
        }
    }

    private func startHTTPPollingFallback() {
        webSocketTask?.cancel()
        webSocketTask = nil
        connectionModeLabel = "HTTP Snapshot"
        pollingTask?.cancel()

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let cleanedHost = self.host.trimmingCharacters(in: .whitespacesAndNewlines)
                let encodedTok = self.activeToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let url = URL(string: "http://\(cleanedHost):\(self.port)/frame.jpg?token=\(encodedTok)&q=75") {
                    do {
                        var req = URLRequest(url: url)
                        if !self.activeToken.isEmpty {
                            req.setValue("Bearer \(self.activeToken)", forHTTPHeaderField: "Authorization")
                        }
                        let (data, resp) = try await self.session.data(for: req)
                        if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                            self.isConnected = true
                            self.lastError = nil
                            self.statusMessage = "Połączono (HTTP Snapshot) z \(cleanedHost):\(self.port)"
                            self.handleIncomingFrameData(data)
                        } else if let http = resp as? HTTPURLResponse {
                            self.isConnected = false
                            self.lastError = "Błąd HTTP \(http.statusCode) z serwera Pulpit PC."
                            self.statusMessage = "Rozłączono"
                            break
                        }
                    } catch {
                        if !Task.isCancelled {
                            self.isConnected = false
                            self.lastError = "Brak połączenia z \(cleanedHost):\(self.port) (\(error.localizedDescription)). Uruchom scripts/pc_remote_desktop_server.py na PC."
                            self.statusMessage = "Błąd połączenia"
                        }
                        break
                    }
                }
                try? await Task.sleep(for: .milliseconds(85))
            }
        }
    }

    private func handleIncomingFrameData(_ data: Data) {
        guard let image = UIImage(data: data) else { return }
        currentFrame = image
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        if w > 0 && h > 0 {
            resolutionLabel = "\(w)×\(h)"
        }
        framesCountInWindow += 1
        let now = Date()
        let dt = now.timeIntervalSince(fpsWindowStart)
        if dt >= 1.0 {
            fpsEstimate = max(1, Int((Double(framesCountInWindow) / dt).rounded()))
            framesCountInWindow = 0
            fpsWindowStart = now
        }
    }

    private func clamp01(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }
}
