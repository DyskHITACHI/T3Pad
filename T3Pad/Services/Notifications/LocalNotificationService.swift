import AudioToolbox
import Foundation
@preconcurrency import UserNotifications

@MainActor
final class LocalNotificationService {
    static let shared = LocalNotificationService()

    private init() {}

    func requestPermissionIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    func notifyThinkingRunCompleted(title: String, modelName: String, thinkingLevel: ThinkingLevel) {
        guard thinkingLevel == .high || thinkingLevel == .extra else { return }

        AudioServicesPlaySystemSound(1007)

        let content = UNMutableNotificationContent()
        content.title = "T3Pad: Ukończono zadanie (\(thinkingLevel.rawValue))"
        content.body = "\(modelName) zakończył analizę: \(title)"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "t3pad.thinking.\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }
}
