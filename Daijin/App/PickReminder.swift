import DaijinCore
import Foundation
import Observation
@preconcurrency import UserNotifications

/// "The cat’s pick: Vidyarthi Bhavan", once a day at a time the user chose. Off
/// until they turn it on. It is worked out on the iPhone a week ahead, and
/// after a week without the app it goes quiet by itself.
@Observable
final class PickReminder: ReminderDelivery {
    struct Setting: Codable, Equatable {
        var isOn = false
        // Before lunch, while there is still something to decide.
        var hour = 11
        var minute = 30
    }

    private(set) var setting: Setting
    /// iOS doesn't let Daijin notify, although the user wants it to.
    private(set) var isBlocked = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var coming: [(day: Date, name: String)] = []
    @ObservationIgnored private var calendar = Calendar.autoupdatingCurrent
    @ObservationIgnored private var last: Task<Void, Never>?
    private static let key = "pickReminder", wishKey = "pickReminderWish"
    private nonisolated static let prefix = "daily-pick-"
    private static let identifiers = (0..<PickPlan.length).map { prefix + String($0) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        setting = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Setting.self, from: $0) } ?? Setting()
        isBlocked = defaults.bool(forKey: Self.wishKey)
    }

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        guard let kept = defaults.data(forKey: Self.key).flatMap({ try? JSONDecoder().decode(Setting.self, from: $0) }) else { return }
        setting = kept
        isBlocked = defaults.bool(forKey: Self.wishKey)
    }

    func turn(on isOn: Bool) async {
        if isOn {
            isBlocked = await !requestPermission()
            // Remembered all the same, so allowing it in iOS is enough.
            guard !isBlocked else { return defaults.set(true, forKey: Self.wishKey) }
        } else {
            isBlocked = false
        }
        defaults.removeObject(forKey: Self.wishKey)
        setting.isOn = isOn
        await keep()
    }

    /// iOS may have been told otherwise since. What the user asked for then
    /// happens now.
    func recheck() async {
        guard isBlocked, await !isDenied() else { return }
        isBlocked = false
        defaults.removeObject(forKey: Self.wishKey)
        setting.isOn = true
        await keep()
    }

    /// The quiet hours changed.
    func scheduleAgain() async { await schedule() }

    func move(hour: Int, minute: Int) async {
        guard setting.hour != hour || setting.minute != minute else { return }
        setting.hour = hour
        setting.minute = minute
        await keep()
    }

    /// The week's places changed, or a day went by.
    func follow(_ coming: [(day: Date, name: String)], calendar: Calendar) async {
        self.coming = coming
        self.calendar = calendar
        await schedule()
    }

    func forget() {
        setting = Setting()
        coming = []
        isBlocked = false
        defaults.removeObject(forKey: Self.key)
        defaults.removeObject(forKey: Self.wishKey)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        clearDelivered()
    }

    private func keep() async {
        if let data = try? JSONEncoder().encode(setting) { defaults.set(data, forKey: Self.key) }
        await schedule()
    }

    /// One after another, or two at once could leave an old one behind.
    private func schedule() async {
        let task = Task { [last] in
            await last?.value
            await replace()
        }
        last = task
        await task.value
    }

    private func replace() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        guard setting.isOn else { return }
        for (identifier, pick) in zip(Self.identifiers, coming) {
            guard let time = calendar.date(bySettingHour: setting.hour, minute: setting.minute, second: 0, of: pick.day).flatMap({ QuietHours.moved($0, calendar: calendar) }),
                  time > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Daijin"
            // A place nobody has been to yet, so it gives nothing away.
            content.body = "The cat’s pick: \(pick.name)"
            content.sound = .default
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
            parts.timeZone = calendar.timeZone
            try? await center.add(UNNotificationRequest(
                identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            ))
        }
    }

    func clearDelivered() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Self.identifiers)
    }

    nonisolated static func isPick(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}
