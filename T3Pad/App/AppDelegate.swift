import BackgroundTasks
import UIKit

@MainActor
final class SceneMetricsHelper {
    /// Uses modern `UIWindowScene.statusBarManager` (avoiding deprecated `UIApplication` status-bar accessors in iPadOS 27).
    static func currentStatusBarHeight() -> CGFloat {
        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return windowScene?.statusBarManager?.statusBarFrame.height ?? 0
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private var backgroundSessionCompletionHandlers: [String: () -> Void] = [:]

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Task {
            await BackgroundExecutionCoordinator.shared.registerAllAtLaunch()
        }
        BackgroundTransferSession.shared.ensureInitialized()

        NotificationCenter.default.addObserver(
            forName: .t3padBackgroundURLSessionDidFinish,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let identifier = notification.object as? String
            Task { @MainActor [weak self] in
                guard let self, let identifier else { return }
                if let handler = self.backgroundSessionCompletionHandlers.removeValue(forKey: identifier) {
                    handler()
                }
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        backgroundSessionCompletionHandlers[identifier] = completionHandler
        BackgroundTransferSession.shared.ensureInitialized()
    }
}
