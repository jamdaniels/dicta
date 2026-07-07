import Foundation
import UserNotifications

enum AppNotification {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func secureInputBlockedInsertion() {
        let content = UNMutableNotificationContent()
        content.title = "Dicta copied the transcript"
        content.body = "Secure input blocked automatic insertion. The transcript is on your clipboard."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func xaiKeyFailedFellBackToLocal() {
        let content = UNMutableNotificationContent()
        content.title = "Dicta used the local model"
        content.body = "Your xAI API key was rejected or missing. Check it in Settings — dictation used local transcription instead."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
