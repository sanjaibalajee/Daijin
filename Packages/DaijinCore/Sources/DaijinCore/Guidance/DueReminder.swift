import Foundation
import Observation

/// How long before a card bill is due the user wants to hear about it.
public struct DueReminder: Hashable, Codable, Sendable {
    public var daysBefore: Int
    public var hour: Int
    public var minute: Int

    public init(daysBefore: Int, hour: Int, minute: Int) {
        self.daysBefore = daysBefore
        self.hour = hour
        self.minute = minute
    }

    public static let suggested = DueReminder(daysBefore: 3, hour: 9, minute: 0)
    public static let choices = [1, 2, 3, 5, 7]

    /// One notice ahead and one on the day itself, for every bill not known to be
    /// paid. Moments that have passed are left out, so nothing comes twice.
    func notices(for bills: [BillStatus], now: Date, calendar: Calendar) -> [DueNotice] {
        // The bank's years, whatever calendar the iPhone shows.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return bills.filter { !$0.isPaid }.flatMap { status in
            [daysBefore, 0].compactMap { days in
                // The day the bank printed, at the user's own time of day.
                var parts = BankDate.calendar.dateComponents([.year, .month, .day], from: status.bill.dueAt)
                parts.hour = hour
                parts.minute = minute
                guard let due = gregorian.date(from: parts), let date = gregorian.date(byAdding: .day, value: -days, to: due), date > now
                else { return DueNotice?.none }
                return DueNotice(date: date, daysLeft: days)
            }
        }
        .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        .sorted { $0.date < $1.date }
    }
}

/// One notification. It never says how much, or on which card: anyone near a
/// locked iPhone can read it.
public struct DueNotice: Hashable, Sendable {
    public var date: Date
    /// Zero on the day the bill is due.
    public var daysLeft: Int
}

/// Shows the reminders. iOS does it in the app, a fake in tests.
@MainActor
public protocol DueDelivery: ReminderDelivery {
    /// Takes back every reminder still to come, then schedules these.
    func replace(with notices: [DueNotice], calendar: Calendar) async
}

/// The optional reminder before a bill is due. Off until the user turns it on.
@MainActor
@Observable
public final class DueReminderModel {
    /// `nil` while it is off.
    public private(set) var reminder: DueReminder?
    /// iOS doesn't let Daijin notify, although the user wants it to.
    public private(set) var isBlocked = false
    public private(set) var isWorking = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let delivery: any DueDelivery
    @ObservationIgnored private var bills: [BillStatus] = []
    @ObservationIgnored private var latest: Task<Void, Never>?
    private static let key = "dueReminder"

    public init(defaults: UserDefaults, delivery: any DueDelivery) {
        self.defaults = defaults
        self.delivery = delivery
        reminder = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(DueReminder.self, from: $0) }
    }

    public func turnOn(_ reminder: DueReminder, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            isBlocked = await !delivery.requestPermission()
            guard !isBlocked else { return }
            await set(reminder, now: now, calendar: calendar)
        }
    }

    /// Other days or another time. Does nothing once the reminder is off.
    public func move(to reminder: DueReminder, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            guard let current = self.reminder, current != reminder else { return }
            await set(reminder, now: now, calendar: calendar)
        }
    }

    public func turnOff(now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            isBlocked = false
            await set(nil, now: now, calendar: calendar)
        }
    }

    /// The bills of the user's own ledger as they stand now. One that was paid
    /// takes its reminders with it.
    public func follow(_ cards: [CardStanding], now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            bills = cards.compactMap(\.bill)
            guard reminder != nil else { return }
            isBlocked = await delivery.isDenied()
            await schedule(now: now, calendar: calendar)
        }
    }

    /// Back from iOS Settings. If Daijin may notify now, what the user asked for
    /// before being sent there happens.
    public func recheck(wanting reminder: DueReminder?, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            guard isBlocked, await !delivery.isDenied() else { return }
            isBlocked = false
            guard let reminder = reminder ?? self.reminder else { return }
            await set(reminder, now: now, calendar: calendar)
        }
    }

    /// The user erased everything.
    public func forget(calendar: Calendar) async {
        await inTurn { [self] in
            reminder = nil
            isBlocked = false
            bills = []
            defaults.removeObject(forKey: Self.key)
            await delivery.replace(with: [], calendar: calendar)
            delivery.clearDelivered()
        }
    }

    private func set(_ reminder: DueReminder?, now: Date, calendar: Calendar) async {
        self.reminder = reminder
        defaults.set(reminder.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
        await schedule(now: now, calendar: calendar)
    }

    private func schedule(now: Date, calendar: Calendar) async {
        await delivery.replace(with: reminder?.notices(for: bills, now: now, calendar: calendar) ?? [], calendar: calendar)
    }

    /// One change after another. Two at once could leave a reminder behind for a
    /// bill that is paid.
    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let task = Task { [latest] in
            await latest?.value
            isWorking = true
            await work()
            isWorking = false
        }
        latest = task
        await task.value
    }
}
