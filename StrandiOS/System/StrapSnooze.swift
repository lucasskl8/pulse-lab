import Foundation
import UserNotifications

/// Snooze for the strap buzz. The strap has no snooze of its own, so the wake-up notification on the
/// phone carries a Snooze button, which sets the strap's alarm again a few minutes later.
@MainActor
enum StrapSnooze {
    /// Minutes, shared with the phone alarm. 0 turns snooze off.
    static let minutesKey = "pulselab.alarm.snoozeMinutes"
    static let choices = [0, 5, 10, 15]
    static var minutes: Int { UserDefaults.standard.object(forKey: minutesKey) as? Int ?? 10 }

    private static let requestId = "pulselab.strapSnooze"

    static func attach(to model: AppModel) {
        registerButton()
        NotificationPresenter.shared.onSnooze = { [weak model] in
            Task { @MainActor in if let model { snooze(model) } }
        }
    }

    /// Puts the button, with its minutes, on the strap alarm's notifications.
    static func registerButton() {
        let actions = minutes > 0
            ? [UNNotificationAction(identifier: NotificationPresenter.snoozeActionId, title: "Snooze \(minutes) min")] : []
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: NotificationPresenter.strapAlarmCategoryId, actions: actions, intentIdentifiers: []),
        ])
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestId])
    }

    private static func snooze(_ model: AppModel) {
        guard minutes > 0, model.behavior.smartAlarmEnabled else { return }
        let seconds = Double(minutes * 60)
        model.setStrapAlarmOnce(at: Date().addingTimeInterval(seconds))
        // Same time on the phone, so the button is there again and a missed buzz still shows.
        let content = UNMutableNotificationContent()
        content.title = "Snooze is over"
        content.body = "Time to get up."
        content.sound = .default
        content.categoryIdentifier = NotificationPresenter.strapAlarmCategoryId
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: requestId, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
    }
}
