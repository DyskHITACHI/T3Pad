import AudioToolbox
import Foundation
import UIKit
@preconcurrency import UserNotifications

/// Obsługuje natywne powiadomienia iPadOS (`.timeSensitive` + dźwięk) oraz ochronę czasu wykonania w tle
/// przy zakończeniu pętli agenta lub długiego zadania.
@MainActor
final class CompletionNotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CompletionNotificationService()

    private var activeBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private override init() {
        super.init()
    }

    func configureAndRequestPermission() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    func notifyAgentRunCompleted(
        title: String,
        modelName: String,
        durationSeconds: Int,
        stepCount: Int,
        succeeded: Bool,
        wasStopped: Bool
    ) {
        AudioServicesPlaySystemSound(1007)

        let formattedDuration = Self.formatDuration(durationSeconds)
        let content = UNMutableNotificationContent()
        if wasStopped {
            content.title = "T3Pad: Zatrzymano agenta po \(formattedDuration)"
            content.body = "\(title) • Zapisano stan po \(stepCount) krokach."
        } else if succeeded {
            content.title = "T3Pad: Ukończono w \(formattedDuration) (\(stepCount) kroków)"
            content.body = "\(modelName) zakończył zadanie: \(title)"
        } else {
            content.title = "T3Pad: Wymagana uwaga po \(formattedDuration)"
            content.body = "Zadanie „\(title)” zatrzymane po błędzie w kroku \(max(1, stepCount))."
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let request = UNNotificationRequest(
            identifier: "t3pad.agent.\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.35, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }

    func notifyThinkingRunCompleted(title: String, modelName: String, thinkingLevel: ThinkingLevel) {
        guard thinkingLevel == .high || thinkingLevel == .extra else { return }
        AudioServicesPlaySystemSound(1007)

        let content = UNMutableNotificationContent()
        content.title = "T3Pad: Ukończono zadanie (\(thinkingLevel.rawValue))"
        content.body = "\(modelName) zakończył analizę: \(title)"
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let request = UNNotificationRequest(
            identifier: "t3pad.thinking.\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.4, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }

    func beginBackgroundGraceTask(reason: String = "T3Pad-Agent-Run") {
        guard activeBackgroundTaskID == .invalid else { return }
        activeBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: reason) { [weak self] in
            Task { @MainActor [weak self] in
                self?.endBackgroundGraceTask()
            }
        }
    }

    func endBackgroundGraceTask() {
        guard activeBackgroundTaskID != .invalid else { return }
        let id = activeBackgroundTaskID
        activeBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    static func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        if mins > 0 {
            return "\(mins)m \(secs)s"
        }
        return "\(secs)s"
    }
}
