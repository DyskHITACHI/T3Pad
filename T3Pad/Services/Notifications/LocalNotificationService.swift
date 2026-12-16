import Foundation

@MainActor
final class LocalNotificationService {
    static let shared = LocalNotificationService()

    private init() {}

    func requestPermissionIfNeeded() async {
        await CompletionNotificationService.shared.configureAndRequestPermission()
    }

    func notifyThinkingRunCompleted(title: String, modelName: String, thinkingLevel: ThinkingLevel) {
        CompletionNotificationService.shared.notifyThinkingRunCompleted(
            title: title,
            modelName: modelName,
            thinkingLevel: thinkingLevel
        )
    }
}
