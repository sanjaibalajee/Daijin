import DaijinCore
import Foundation
import Observation

/// What this iPhone alone remembers about plans and notes: which envelopes
/// were opened in front of the user, what was explained once, whom they asked,
/// which lines they saw, and the reminder before a plan. None of it is sent,
/// and it holds identifiers and times only.
@Observable
final class TogetherKeeper {
    private struct Memory: Codable, Equatable {
        /// Notes whose words the user has seen.
        var read: Set<LeftNote.ID> = []
        /// It was said that a note opens once its reader has been there.
        var hasExplainedNotes = false
        /// iOS was asked whether Daijin may remind.
        var hasAskedToRemind = false
        // By the plan's identifier. Optional, or what an older version wrote couldn't be read.
        /// When the newest line on it was written that the user has seen.
        var linesSeen: [String: Date]?
        /// Everyone the user asked to a plan of their own. The server leaves
        /// out whoever left, so this is how the user hears of it.
        var asked: [String: [SocialProfile.ID]]?
        /// What they put in their calendar.
        var inCalendar: [String: CalendarNote]?
    }

    /// A plan as it was when it went into the user's calendar.
    struct CalendarNote: Codable, Equatable {
        var startsAt: Date
        var place: SharedPlan.Option.ID?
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

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        if let kept = defaults.data(forKey: Self.key).flatMap({ try? JSONDecoder().decode(Memory.self, from: $0) }) { own = kept }
    }

    // MARK: - Notes

    func read(inSample: Bool) -> Set<LeftNote.ID> { (inSample ? sample : own).read }

    func markRead(_ note: LeftNote.ID, inSample: Bool) {
        guard !read(inSample: inSample).contains(note) else { return }
        change(inSample) { $0.read.insert(note) }
    }

    func explainsNotes(inSample: Bool) -> Bool { !(inSample ? sample : own).hasExplainedNotes }

    func didExplainNotes(inSample: Bool) { change(inSample) { $0.hasExplainedNotes = true } }

    // MARK: - Plans

    func linesSeen(on plan: SharedPlan.ID, inSample: Bool) -> Date? { (inSample ? sample : own).linesSeen?[plan.rawValue] }

    func markLinesSeen(on plan: SharedPlan.ID, upTo date: Date, inSample: Bool) {
        guard linesSeen(on: plan, inSample: inSample).map({ $0 < date }) ?? true else { return }
        change(inSample) { $0.linesSeen = ($0.linesSeen ?? [:]).merging([plan.rawValue: date]) { $1 } }
    }

    func asked(to plan: SharedPlan.ID, inSample: Bool) -> [SocialProfile.ID]? { (inSample ? sample : own).asked?[plan.rawValue] }

    /// The user asked these and nobody else. `nil` forgets the plan.
    func setAsked(_ people: [SocialProfile.ID]?, to plan: SharedPlan.ID, inSample: Bool) {
        guard asked(to: plan, inSample: inSample) != people else { return }
        change(inSample) { $0.asked = ($0.asked ?? [:]).filter { $0.key != plan.rawValue }.merging(people.map { [plan.rawValue: $0] } ?? [:]) { $1 } }
    }

    func inCalendar(_ plan: SharedPlan.ID, inSample: Bool) -> CalendarNote? { (inSample ? sample : own).inCalendar?[plan.rawValue] }

    func setInCalendar(_ note: CalendarNote, _ plan: SharedPlan.ID, inSample: Bool) {
        change(inSample) { $0.inCalendar = ($0.inCalendar ?? [:]).merging([plan.rawValue: note]) { $1 } }
    }

    /// The plans were read. Whoever is on one of the user's own was asked, also
    /// from their other iPhone, and of a plan that is gone nothing is kept.
    func keepUp(with plans: [PlanItem], inSample: Bool) {
        let before = inSample ? sample : own
        var memory = before
        let ids = Set(plans.map(\.id.rawValue))
        memory.linesSeen = before.linesSeen?.filter { ids.contains($0.key) }
        memory.inCalendar = before.inCalendar?.filter { ids.contains($0.key) }
        var asked = (before.asked ?? [:]).filter { ids.contains($0.key) }
        for plan in plans where plan.isMine && plan.status != .cancelled {
            var people = asked[plan.id.rawValue] ?? []
            for id in plan.people.map(\.id) + plan.hiddenIDs where id != plan.owner.id && !people.contains(id) { people.append(id) }
            asked[plan.id.rawValue] = people
        }
        if before.asked != nil || !asked.isEmpty { memory.asked = asked }
        if memory != before { change(inSample) { $0 = memory } }
    }

    private func change(_ inSample: Bool, _ work: (inout Memory) -> Void) {
        if inSample { return work(&sample) }
        work(&own)
        if let data = try? JSONEncoder().encode(own) { defaults.set(data, forKey: Self.key) }
    }

    // MARK: - The reminder before a plan

    /// The first plan was made, or the first answered with In, which is when a
    /// reminder makes sense. Asked once.
    func askToRemind(calendar: Calendar) async {
        guard !own.hasAskedToRemind else { return }
        change(false) { $0.hasAskedToRemind = true }
        // What was handed over before iOS allowed it never rings.
        if await delivery.requestPermission() { await scheduleAgain(calendar: calendar) }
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
