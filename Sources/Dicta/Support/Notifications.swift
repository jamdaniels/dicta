import Foundation
import UserNotifications

enum AppNotification {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func secureInputBlockedInsertion() {
        post(
            title: "Dicta copied the transcript",
            body: "Secure input blocked automatic insertion. The transcript is on your clipboard."
        )
    }

    static func cloudKeyFailedFellBackToLocal(reason: String) {
        post(
            title: "Dicta used the local model",
            body: "\(reason). Dictation used local transcription instead."
        )
    }

    private static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
