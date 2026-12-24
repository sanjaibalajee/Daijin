import Foundation
import Observation

/// What every kind of reminder needs from iOS.
@MainActor
public protocol ReminderDelivery {
    /// Asks the first time, and answers at once from then on.
    func requestPermission() async -> Bool
    func isDenied() async -> Bool
    /// Takes away the ones already on the lock screen.
    func clearDelivered()
}

/// Shows the weekly reminder. iOS does it in the app, a fake in tests.
@MainActor
public protocol NudgeDelivery: ReminderDelivery {
    /// Takes back every reminder still to come, then schedules these.
    func replace(with dates: [Date], calendar: Calendar) async
}

/// The optional weekly reminder. Off until the user turns it on, and only then
/// does iOS ask about notifications.
@MainActor
@Observable
public final class NudgeModel {
    public private(set) var plan: NudgePlan
    /// iOS doesn't let Daijin notify, although the user wants it to.
    public private(set) var isBlocked = false
    public private(set) var isWorking = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let delivery: any NudgeDelivery
    @ObservationIgnored private var latest: Task<Void, Never>?
    private static let key = "weeklyNudge"

    public init(defaults: UserDefaults, delivery: any NudgeDelivery) {
        self.defaults = defaults
        self.delivery = delivery
        plan = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(NudgePlan.self, from: $0) } ?? NudgePlan()
    }

    public func turnOn(_ nudge: WeeklyNudge, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            isBlocked = await !delivery.requestPermission()
            guard !isBlocked else { return }
            await schedule(nudge, now: now, calendar: calendar)
        }
    }

    /// Another day or time. Does nothing once the reminder is off.
    public func move(to nudge: WeeklyNudge, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            guard let current = plan.nudge, current != nudge else { return }
            await schedule(nudge, now: now, calendar: calendar)
        }
    }

    public func turnOff(now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            isBlocked = false
            await schedule(nil, now: now, calendar: calendar)
        }
    }

    /// iOS holds a limited number of reminders, so each visit adds later ones.
    public func extend(now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            guard let nudge = plan.nudge else { return }
            isBlocked = await delivery.isDenied()
            await schedule(nudge, now: now, calendar: calendar)
        }
    }

    /// Back from iOS Settings. If Daijin may notify now, what the user asked for
    /// before being sent there happens: `nudge`, or else what was set already.
    public func recheck(wanting nudge: WeeklyNudge?, now: Date = .now, calendar: Calendar) async {
        await inTurn { [self] in
            guard isBlocked, await !delivery.isDenied() else { return }
            isBlocked = false
            guard let nudge = nudge ?? plan.nudge else { return }
            await schedule(nudge, now: now, calendar: calendar)
        }
    }

    /// The user erased everything.
    public func forget(calendar: Calendar) async {
        await inTurn { [self] in
            plan = NudgePlan()
            isBlocked = false
            defaults.removeObject(forKey: Self.key)
            await delivery.replace(with: [], calendar: calendar)
            delivery.clearDelivered()
        }
    }

    /// One change after another. Two at once could leave a reminder behind that
    /// the plan doesn't know.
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

    private func schedule(_ nudge: WeeklyNudge?, now: Date, calendar: Calendar) async {
        plan.set(nudge, now: now, calendar: calendar)
        // Written first: iOS must never hold a date Daijin doesn't know about.
        if let data = try? JSONEncoder().encode(plan) { defaults.set(data, forKey: Self.key) }
        await delivery.replace(with: plan.dates, calendar: calendar)
    }
}
