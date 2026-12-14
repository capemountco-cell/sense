import Foundation
import UserNotifications
import SenseKit

/// Daily check-in reminders and heart-rate alerts as local notifications.
enum ReminderScheduler {
    static let category = "SENSE_REMINDER"
    static let startAction = "START_SESSION"
    static let breatheAction = "BREATHE"
    private static let prefix = "reminder-"

    static func registerCategories() {
        let start = UNNotificationAction(identifier: startAction, title: "Start session", options: [.foreground])
        let breathe = UNNotificationAction(identifier: breatheAction, title: "Breathe", options: [.foreground])
        let cat = UNNotificationCategory(identifier: category, actions: [start], intentIdentifiers: [], options: [])
        let alertCat = UNNotificationCategory(identifier: "SENSE_ALERT", actions: [breathe], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([cat, alertCat])
    }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func reschedule(_ settings: AppSettings) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
        guard settings.remindersEnabled else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        for r in settings.reminders {
            let content = UNMutableNotificationContent()
            content.title = settings.name.isEmpty ? "Time to check in" : "Time to check in, \(settings.name)"
            content.body = "Start a monitoring session on your Apple Watch and notice how your body feels."
            content.sound = .default
            content.categoryIdentifier = category
            content.interruptionLevel = .timeSensitive
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: r.hour, minute: r.minute), repeats: true)
            try? await center.add(UNNotificationRequest(identifier: "\(prefix)\(r.id)", content: content, trigger: trigger))
        }
    }

    static func postAlert(level: AlertLevel, bpm: Double) {
        let content = UNMutableNotificationContent()
        content.title = level.isHigh ? "Your heart rate is \(level.label.lowercased())" : "Your heart rate is \(level.label.lowercased())"
        content.body = "\(Int(bpm.rounded())) bpm. Take a moment: notice your body, and try a slow breath."
        content.sound = .default
        content.categoryIdentifier = "SENSE_ALERT"
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alert-\(UUID().uuidString)", content: content, trigger: nil))
    }
}
