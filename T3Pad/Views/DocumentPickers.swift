import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

struct DocumentImportPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultiple: Bool
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
        controller.allowsMultipleSelection = allowsMultiple
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

struct T3PadWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    var onConsoleLog: ((PreviewConsoleEntry) -> Void)?
    var onPageTitleChange: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onConsoleLog: onConsoleLog, onPageTitleChange: onPageTitleChange)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "t3padConsole")
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isInspectable = true
        context.coordinator.lastLoadedURL = url
        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastLoadedURL != url || context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastLoadedURL = url
            context.coordinator.lastReloadToken = reloadToken
            webView.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "t3padConsole")
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastLoadedURL: URL?
        var lastReloadToken: Int = 0
        let onConsoleLog: ((PreviewConsoleEntry) -> Void)?
        let onPageTitleChange: ((String) -> Void)?

        init(
            onConsoleLog: ((PreviewConsoleEntry) -> Void)?,
            onPageTitleChange: ((String) -> Void)?
        ) {
            self.onConsoleLog = onConsoleLog
            self.onPageTitleChange = onPageTitleChange
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let title = webView.title, !title.isEmpty {
                onPageTitleChange?(title)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onConsoleLog?(PreviewConsoleEntry(
                id: UUID(),
                level: "error",
                message: error.localizedDescription,
                timestamp: Date()
            ))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "t3padConsole",
                  let dict = message.body as? [String: Any],
                  let msg = dict["message"] as? String else {
                return
            }
            let level = (dict["level"] as? String) ?? "log"
            onConsoleLog?(PreviewConsoleEntry(
                id: UUID(),
                level: level,
                message: msg,
                timestamp: Date()
            ))
        }
    }
}
