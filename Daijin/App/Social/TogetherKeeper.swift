import DaijinCore
import Foundation
import Observation

/// What this iPhone alone remembers about plans and notes: which envelopes
/// were opened in front of the user, what was explained once, and the reminder
/// before a plan. None of it is sent, and it holds identifiers only.
@Observable
final class TogetherKeeper {
    private struct Memory: Codable, Equatable {
        /// Notes whose words the user has seen.
        var read: Set<LeftNote.ID> = []
        /// It was said that a note opens once its reader has been there.
        var hasExplainedNotes = false
        /// iOS was asked whether Daijin may remind.
        var hasAskedToRemind = false
    }

    private var own: Memory
    /// The sample's, kept only while the app runs.
    private var sample = Memory()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let delivery: any PlanDelivery
    /// What iOS was last handed, so that not every read hands it over again.
    @ObservationIgnored private var scheduled: [PlanReminder]?
    @ObservationIgnored private var last: Task<Void, Never>?
    private static let key = "social.together"

    init(defaults: UserDefaults, delivery: any PlanDelivery = NotificationPlans()) {
        self.defaults = defaults
        self.delivery = delivery
        own = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
    }

    // MARK: - Notes

    func read(inSample: Bool) -> Set<LeftNote.ID> { (inSample ? sample : own).read }

    func markRead(_ note: LeftNote.ID, inSample: Bool) {
        guard !read(inSample: inSample).contains(note) else { return }
        change(inSample) { $0.read.insert(note) }
    }

    func explainsNotes(inSample: Bool) -> Bool { !(inSample ? sample : own).hasExplainedNotes }

    func didExplainNotes(inSample: Bool) { change(inSample) { $0.hasExplainedNotes = true } }

    private func change(_ inSample: Bool, _ work: (inout Memory) -> Void) {
        if inSample { return work(&sample) }
        work(&own)
        if let data = try? JSONEncoder().encode(own) { defaults.set(data, forKey: Self.key) }
    }

    // MARK: - The reminder before a plan

    /// The first plan was made, which is when a reminder makes sense. Asked once.
    func askToRemind() async {
        guard !own.hasAskedToRemind else { return }
        change(false) { $0.hasAskedToRemind = true }
        _ = await delivery.requestPermission()
    }

    /// The plans were read again. One that moved, or is off, takes its reminder along.
    func follow(_ plans: [PlanItem], now: Date, calendar: Calendar) async {
        let coming = PlanReminder.coming(from: plans, now: now, calendar: calendar)
        guard coming != scheduled else { return }
        scheduled = coming
        await replace(with: coming, calendar: calendar)
    }

    /// The quiet hours changed.
    func scheduleAgain(calendar: Calendar) async {
        if let scheduled { await replace(with: scheduled, calendar: calendar) }
    }

    func clearDelivered() { delivery.clearDelivered() }

    /// Nobody is signed in any more, so nothing may ring for their plans.
    func forgetReminders() {
        scheduled = nil
        delivery.clearDelivered()
        Task { await replace(with: [], calendar: .autoupdatingCurrent) }
    }

    func forget() {
        own = Memory()
        defaults.removeObject(forKey: Self.key)
        forgetReminders()
    }

    /// One after another, or two at once could leave an old one behind.
    private func replace(with coming: [PlanReminder], calendar: Calendar) async {
        let task = Task { [last, delivery] in
            await last?.value
            await delivery.replace(with: coming, calendar: calendar)
        }
        last = task
        await task.value
    }
}
