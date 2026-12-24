import DaijinCore
import Foundation
@preconcurrency import UserNotifications

extension ReminderDelivery {
    fileprivate var center: UNUserNotificationCenter { .current() }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func isDenied() async -> Bool {
        await center.notificationSettings().authorizationStatus == .denied
    }

    fileprivate func trigger(_ parts: DateComponents, isFirst: Bool) -> UNNotificationTrigger {
        #if DEBUG
        // A UI test can't wait for the weekend, or for a bill.
        if isFirst, ProcessInfo.processInfo.environment["DAIJIN_NUDGE_SOON"] != nil {
            return UNTimeIntervalNotificationTrigger(timeInterval: 8, repeats: false)
        }
        #endif
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }
}

/// Hands the reminders before a bill is due to iOS.
struct NotificationDues: DueDelivery {
    private static let prefix = "bill-due-"
    /// Two for each card, with room to spare. iOS holds 64 in all.
    private static let identifiers = (0..<24).map { prefix + String($0) }

    func replace(with notices: [DueNotice], calendar: Calendar) async {
        center.removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        for (identifier, notice) in zip(Self.identifiers, notices) {
            let content = UNMutableNotificationContent()
            content.title = "Daijin"
            // Asks rather than claims: the payment may not have reached Daijin yet.
            content.body = switch notice.daysLeft {
            case 0: "A card bill is due today. Is it paid?"
            case 1: "A card bill is due tomorrow."
            default: "A card bill is due in \(notice.daysLeft) days."
            }
            content.sound = .default
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: notice.date)
            parts.timeZone = calendar.timeZone
            try? await center.add(UNNotificationRequest(
                identifier: identifier, content: content, trigger: trigger(parts, isFirst: identifier == Self.identifiers.first)
            ))
        }
    }

    func clearDelivered() {
        center.removeDeliveredNotifications(withIdentifiers: Self.identifiers)
    }

    static func isDue(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}

/// Hands the weekly reminder to iOS.
struct NotificationNudges: NudgeDelivery {
    private static let prefix = "weekly-nudge-"
    private static let identifiers = (0..<NudgePlan.length).map { prefix + String($0) }

    func replace(with dates: [Date], calendar: Calendar) async {
        center.removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        for (identifier, date) in zip(Self.identifiers, dates) {
            let content = UNMutableNotificationContent()
            // Seen by anyone near a locked iPhone, so it says nothing about money.
            content.title = "Daijin"
            content.body = "Time to look at your week."
            content.sound = .default
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            // Fixed to the moment in the plan, wherever the iPhone travels.
            parts.timeZone = calendar.timeZone
            try? await center.add(UNNotificationRequest(
                identifier: identifier, content: content, trigger: trigger(parts, isFirst: identifier == Self.identifiers.first)
            ))
        }
    }

    func clearDelivered() {
        center.removeDeliveredNotifications(withIdentifiers: Self.identifiers)
    }

    static func isNudge(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}

/// Opens the week, or Home with its bill on top, when a reminder is tapped. Also
/// when that starts the app.
final class NudgeTap: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NudgeTap()
    private weak var app: AppModel?

    func listen(for app: AppModel) {
        self.app = app
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        let isTap = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            guard isTap else { return }
            if NotificationNudges.isNudge(identifier) {
                app?.requestedTab = .home
                app?.wantsWeek = true
            } else if NotificationDues.isDue(identifier) {
                app?.requestedTab = .home
                app?.wantsBills = true
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}
