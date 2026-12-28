import Foundation
import UserNotifications

enum AppNotification {
    static func cloudFailedFellBackToLocal(reason: String) {
        post(
            title: "Dicta used the local model",
            body: "\(reason). Dictation used local transcription instead."
        )
    }

    static func usedOtherLocalModel(selected: TranscriptionProvider, used: TranscriptionProvider) {
        post(
            title: "Dicta used \(used.displayName)",
            body: "\(selected.displayName) isn't available. Check Transcription in Settings."
        )
    }

    static func updateAvailable(version: String) {
        post(
            title: "Dicta \(version) is available",
            body: "Install it from the menu bar icon."
        )
    }

    /// Asks for permission the first time there is something to say.
    private static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                AppLog.app.notice("notification not allowed: \(title, privacy: .public)")
                return
            }
            try? await center.add(request)
        }
    }
}
