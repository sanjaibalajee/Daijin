import DaijinCore
import Foundation
import UIKit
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
            guard let date = QuietHours.moved(notice.date, calendar: calendar) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Daijin"
            // Asks rather than claims: the payment may not have reached Daijin yet.
            content.body = switch notice.daysLeft {
            case 0: "A card bill is due today. Is it paid?"
            case 1: "A card bill is due tomorrow."
            default: "A card bill is due in \(notice.daysLeft) days."
            }
            content.sound = .default
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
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
        for (identifier, planned) in zip(Self.identifiers, dates) {
            guard let date = QuietHours.moved(planned, calendar: calendar) else { continue }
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

/// What reminds of a plan. iOS does it in the app.
@MainActor
protocol PlanDelivery: ReminderDelivery {
    /// Takes back every reminder still to come, then schedules these.
    func replace(with reminders: [PlanReminder], calendar: Calendar) async
}

/// Hands the reminders two hours before a plan to iOS.
struct NotificationPlans: PlanDelivery {
    private nonisolated static let prefix = "plan-soon-"
    private nonisolated static let planKey = "plan"
    private static let identifiers = (0..<PlanReminder.most).map { prefix + String($0) }

    func replace(with reminders: [PlanReminder], calendar: Calendar) async {
        center.removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        for (identifier, reminder) in zip(Self.identifiers, reminders) {
            // After the quiet hours it may be too late to be of any use.
            guard let date = QuietHours.moved(reminder.date, calendar: calendar), date < reminder.date + PlanReminder.lead else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Daijin"
            // Never where, and never with whom: anyone near the iPhone reads it.
            content.body = date == reminder.date ? "\(reminder.meal.name) is in two hours." : "\(reminder.meal.name) is coming up."
            content.sound = .default
            content.userInfo = [Self.planKey: reminder.id.rawValue]
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            parts.timeZone = calendar.timeZone
            try? await center.add(UNNotificationRequest(
                identifier: identifier, content: content, trigger: trigger(parts, isFirst: identifier == Self.identifiers.first)
            ))
        }
    }

    func clearDelivered() {
        center.removeDeliveredNotifications(withIdentifiers: Self.identifiers)
    }

    nonisolated static func plan(in userInfo: [AnyHashable: Any]) -> SharedPlan.ID? { (userInfo[planKey] as? String).map { .init($0) } }
}

/// What asks for the photo after a payment. iOS does it in the app.
protocol CapturePrompts: ReminderDelivery {
    /// Asks, once, for the photo of the payment behind this window.
    func post(for windowID: String, until closesAt: Date) async
}

/// Hands "Take your photo" to iOS. One at a time: a newer one replaces it.
///
/// It comes in the quiet hours too: whoever paid a moment ago is up and has the
/// iPhone in the hand, and later there is nothing left to photograph.
struct NotificationCapturePrompts: CapturePrompts {
    /// What can be answered on the notification itself.
    nonisolated enum Answer: String {
        case notNow = "capture-not-now", neverHere = "capture-never-here"
    }

    private nonisolated static let identifier = "capture-window"
    private nonisolated static let windowKey = "window"

    /// Told to iOS at each launch, as it forgets what it doesn't hear again.
    static let category = UNNotificationCategory(
        identifier: identifier,
        actions: [
            UNNotificationAction(identifier: Answer.notNow.rawValue, title: "Not now"),
            UNNotificationAction(identifier: Answer.neverHere.rawValue, title: "Not a place to eat"),
        ],
        intentIdentifiers: []
    )

    func post(for windowID: String, until closesAt: Date) async {
        let content = UNMutableNotificationContent()
        // Seen by anyone near a locked iPhone: never what was paid, or where.
        content.title = "Daijin"
        content.body = "Take your photo"
        content.sound = .default
        content.userInfo = [Self.windowKey: windowID]
        content.categoryIdentifier = Self.identifier
        // Half an hour is all there is, so it may break through a Focus where
        // the app is allowed to. Without that it is an ordinary notification.
        let settings = await center.notificationSettings()
        content.interruptionLevel = settings.timeSensitiveSetting == .enabled ? .timeSensitive : .active
        try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
    }

    func clearDelivered() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    nonisolated static func isCapture(_ identifier: String) -> Bool { identifier == self.identifier }

    /// The window a tapped notification was about.
    nonisolated static func windowID(in userInfo: [AnyHashable: Any]) -> String? { userInfo[windowKey] as? String }
}

/// Opens the week, Home with its bill on top, or the camera, when a
/// notification is tapped. Also when that starts the app.
final class NudgeTap: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NudgeTap()
    private weak var app: AppModel?

    func listen(for app: AppModel) {
        self.app = app
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories([NotificationCapturePrompts.category])
        // The same answer from the Lock Screen's own card.
        AppDoor.notNow = { [weak app] in await app?.capture.notNow($0) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        let isTap = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        let answer = NotificationCapturePrompts.Answer(rawValue: response.actionIdentifier)
        let windowID = NotificationCapturePrompts.windowID(in: response.notification.request.content.userInfo)
        let subject = FriendNotices.subject(in: response.notification.request.content.userInfo)
        let plan = NotificationPlans.plan(in: response.notification.request.content.userInfo)
        let isPushed = FriendNotices.isPushed(response.notification.request.content.userInfo)
        Task { @MainActor in
            if let answer, let windowID {
                // Answered without opening Daijin, which iOS would soon put to sleep again.
                let moment = BorrowedMoment()
                switch answer {
                case .notNow: await app?.capture.notNow(windowID)
                case .neverHere: await app?.capture.neverAsk(after: windowID)
                }
                return moment.end()
            }
            guard isTap else { return }
            if NotificationCapturePrompts.isCapture(identifier) {
                // Straight to the camera, before anything else is drawn. It sees to open sheets itself.
                app?.capture.openFromNotice(windowID)
                return
            }
            // Whatever was left open would hide what the notification is about.
            FrontScreen.clear()
            if isPushed {
                app?.social.openNotice(subject)
            } else if NotificationNudges.isNudge(identifier) {
                app?.tab = .money
                app?.wantsWeek = true
            } else if NotificationDues.isDue(identifier) {
                app?.tab = .money
                app?.wantsBills = true
            } else if PickReminder.isPick(identifier) {
                app?.tab = .map
                app?.wantsRound = true
            } else if let plan {
                app?.social.show(.plan(plan))
            } else if FriendNotices.isFriends(identifier) {
                app?.social.openNotice(subject)
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // With the app in front Friends shows it by itself, as it does with
        // what it finds on its own.
        guard !FriendNotices.isPushed(notification.request.content.userInfo) else {
            Task { @MainActor in await app?.social.refresh(force: false) }
            return completionHandler([])
        }
        guard NotificationCapturePrompts.isCapture(notification.request.identifier) else { return completionHandler([.banner, .list]) }
        // The strip asks already, or the camera is open. On the way out of the
        // app, or under Wallet, nobody sees either.
        nonisolated(unsafe) let answer = completionHandler
        Task { @MainActor in answer(UIApplication.shared.applicationState == .active ? [] : [.banner, .list]) }
    }
}
