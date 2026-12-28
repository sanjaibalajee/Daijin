import DaijinCore
import Foundation
import Observation

/// What the map has to show today, one stop after another: friends' new
/// visits, a photo from this day in an earlier month, and one place the user
/// hasn't been to, picked by the cat. After three days without anything new
/// from friends, one of their visits from before stands first.
///
/// It is over in half a minute and then leaves the map alone until tomorrow.
/// A day nobody looked at is never mentioned.
@Observable
final class DailyRound {
    enum Stop: Identifiable, Equatable {
        case visit(FeedItem)
        case memory(Visit, Place, ago: String)
        case pick(Pick)

        var id: String {
            switch self {
            case .visit(let item): "visit.\(item.id.rawValue)"
            case .memory(let visit, _, _): "memory.\(visit.id.rawValue)"
            case .pick(let pick): "pick.\(pick.place.id.rawValue)"
            }
        }
    }

    /// Where the cat wants to go today, and why.
    struct Pick: Equatable {
        var place: Place
        var why: Why?
        /// There is another place it could be.
        var hasMore = false

        enum Why: Equatable {
            /// A friend has been there, by their first name.
            case friend(String)
            case saved
            /// Well known where it is.
            case known
        }
    }

    /// What is left of today.
    private(set) var stops: [Stop] = []
    /// What a day without news looks back at. Its stop is a `.visit`, which the
    /// map flies to like any other, and `isEarlier` tells them apart.
    private(set) var quiet: QuietDay?
    /// The round on screen, which news arriving meanwhile doesn't change.
    private(set) var running: [Stop] = []
    private(set) var index = 0
    /// The newest friend's visit there was when the round began, in it or not.
    @ObservationIgnored private var newestWaiting: Date?
    /// What the days were filled from, for another place today.
    @ObservationIgnored private var candidates: [PickCandidate] = []
    @ObservationIgnored private var closed: Set<Place.ID> = []

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let defaults: UserDefaults
    let reminder: PickReminder
    /// The sample's day, kept only while the app runs.
    @ObservationIgnored private var sample = Saved()

    /// The cat's places for today and the days after it, for the widget.
    private(set) var coming: [(day: Date, place: Place)] = []

    /// Today's place, also after the round was looked at. Gone at midnight.
    private(set) var today: Pick?

    /// The ledger whose day was read. Until then nobody knows what there is.
    private(set) var loaded: LedgerKind?

    private static let key = "dailyRound"
    /// More than this is a feed, and there is one.
    private static let mostVisits = 6

    private struct Saved: Codable {
        var plan = PickPlan()
        var city: City?
        /// Instead of a city, a town without a list of places.
        var town: Town.ID?
        /// The day whose memory and pick were looked at.
        var doneOn: Date?
        /// Friends' visits up to this moment were waiting when that day's round
        /// began. More than fit in it stay new in the feed and wait for tomorrow.
        var doneUpTo: Date?
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        reminder = PickReminder(defaults: defaults)
    }

    func attach(to app: AppModel) { self.app = app }

    var current: Stop? { running.indices.contains(index) ? running[index] : nil }
    var isLast: Bool { index >= running.count - 1 }

    /// A friend's visit from before, and not one the user hasn't seen.
    func isEarlier(_ item: FeedItem) -> Bool { quiet?.item.id == item.id }

    // MARK: - What there is

    func load() async {
        guard let app, let journal = app.journal, !app.catalogue.places.isEmpty else { return }
        // Without friends' places the week would lose the days they gave it.
        guard !(app.social.isOffered && app.social.phase == .opening) else { return }
        await app.loadAtlas()
        let now = app.clock, calendar = app.calendar
        do {
            let pins = try await journal.mapPins(), visits = try await journal.visits()
            let last = try await journal.lastVisit(asOf: now), closed = Set(try await journal.closedPlaces().map(\.id))
            let lookingBack = await app.lookBack(on: now)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // A town has no starter places: there the cat picks from what was saved and what friends shared.
            // Whoever eats out in another town by now is picked something there, and not at home. Where
            // nobody knows the town there is no pick.
            let here = app.surroundings(last: last), city = here?.city, town = here?.town
            func isHome(_ spot: Coordinate) -> Bool { here?.holds(spot, atlas: app.atlas) ?? false }

            // Where the user hasn't been, in the city they are at home in.
            var known: [Place.ID: Place] = [:]
            var candidates: [PickCandidate] = []
            var friends: [Place.ID: String] = [:]
            let been = Set(pins.filter { $0.visitCount > 0 }.map(\.id))
            func add(_ place: Place, _ reason: PickCandidate.Reason) {
                guard known[place.id] == nil, !closed.contains(place.id), isHome(place.coordinate) else { return }
                known[place.id] = place
                if !been.contains(place.id) { candidates.append(PickCandidate(place.id, reason)) }
            }
            for item in app.social.weeks.flatMap(\.items) {
                let spot = SharedSpot(item)
                // What Apple calls a place is never written down, and a reminder would be.
                guard spot.appleID == nil || app.social.own(spot) != nil else { continue }
                guard let place = app.social.keepable(spot) else { continue }
                add(place, .friend)
                if friends[place.id] == nil, !app.social.isMine(item) { friends[place.id] = item.author.firstName }
            }
            for pin in pins { add(pin.place, .saved) }
            for seed in app.catalogue.places where city != nil && seed.city == city && !seed.isChain && seed.score >= 40 { add(seed.place(now: now), .starter) }

            var saved = saved(app)
            if saved.city != city || saved.town != town?.id {
                saved.plan.startOver()
                saved.city = city
                saved.town = town?.id
            }
            saved.plan.extend(from: candidates, closed: closed, now: now, calendar: calendar)
            save(saved, app)
            self.candidates = candidates
            self.closed = closed

            let isDone = saved.doneOn.map { calendar.isDate($0, inSameDayAs: now) } ?? false
            let doneUpTo = isDone ? saved.doneUpTo ?? .distantPast : .distantPast
            var stops = newVisits(app).filter { $0.visit.visibleAt > doneUpTo }.prefix(Self.mostVisits).map(Stop.visit)
            let earlier = stops.isEmpty && !isDone ? lookingBack : nil
            // The round on screen goes on knowing what its first stop is.
            if running.isEmpty { quiet = earlier }
            if let earlier { stops.append(.visit(earlier.item)) }
            if !isDone {
                let places = Dictionary(pins.map { ($0.id, $0.place) }, uniquingKeysWith: { first, _ in first })
                if let memory = Self.memory(in: visits, places: places, now: now, calendar: calendar) { stops.append(memory) }
            }
            today = saved.plan.day(on: now, calendar: calendar).flatMap { day in
                known[day.place].map { Pick(place: $0, why: Self.why(day.reason, friend: friends[day.place]), hasMore: candidates.count > 1) }
            }
            if !isDone, let today { stops.append(.pick(today)) }
            self.stops = stops
            coming = saved.plan.days.compactMap { day in known[day.place].map { (day.date, $0) } }
            loaded = journal.kind
            app.widget.changed()
            app.spotlight.follow()
            if !app.isDemo {
                let coming = saved.plan.days.filter { !isDone || !calendar.isDate($0.date, inSameDayAs: now) }.compactMap { day in known[day.place].map { (day.date, $0.name) } }
                await reminder.follow(coming, calendar: calendar)
            }
        } catch {
            // The map says what is wrong with the journal. The round waits.
        }
    }

    /// Friends' visits the user hasn't seen, oldest first.
    private func newVisits(_ app: AppModel) -> [FeedItem] {
        #if DEBUG
        if QuietDebug.isOn { return [] }
        #endif
        return app.social.newVisits
    }

    private static func why(_ reason: PickCandidate.Reason?, friend: String?) -> Pick.Why? {
        switch reason {
        case .friend: friend.map(Pick.Why.friend)
        case .saved: .saved
        case .starter: .known
        case nil: nil
        }
    }

    /// Another place for today, everywhere it is named. `false` when there is none.
    func another() async -> Bool {
        guard let app else { return false }
        var saved = saved(app)
        guard saved.plan.another(from: candidates, closed: closed, now: app.clock, calendar: app.calendar) else { return false }
        save(saved, app)
        await load()
        // The round on screen shows it where the old one stood.
        if let today, let place = running.firstIndex(where: { if case .pick = $0 { true } else { false } }) { running[place] = .pick(today) }
        return true
    }

    /// A photo from this day in an earlier month or year: the oldest there is.
    static func memory(in visits: [Visit], places: [Place.ID: Place], now: Date, calendar: Calendar) -> Stop? {
        // The round stands on the map, so a photo without a place has no stop.
        let placed = visits.filter { $0.placeID.map { places[$0] != nil } ?? false }
        guard let memory = PhotoMemory.find(in: placed, on: now, calendar: calendar), let place = memory.visit.placeID.flatMap({ places[$0] }) else { return nil }
        return .memory(memory.visit, place, ago: PhotoMemory.words(monthsAgo: memory.monthsAgo))
    }

    // MARK: - Going round

    func begin() {
        running = stops
        index = 0
        newestWaiting = app.flatMap { newVisits($0).last?.visit.visibleAt }
    }

    /// Goes on to the next stop. `false` when that was the last one.
    func next() -> Bool {
        guard index + 1 < running.count else { return false }
        index += 1
        return true
    }

    /// The sheet went, at the end or before it. What was seen is seen.
    func end() async {
        guard let app, !running.isEmpty else { return }
        let seen = running.prefix(index + 1), reachedEnd = isLast
        running = []
        index = 0
        let left = stops.filter { stop in !seen.contains { $0.id == stop.id } }
        if reachedEnd {
            var saved = saved(app)
            saved.doneOn = app.clock
            saved.doneUpTo = newestWaiting ?? saved.doneUpTo
            save(saved, app)
        }
        stops = reachedEnd ? [] : left
        // Oldest first, so what was seen is everything up to the last one shown.
        let last = seen.compactMap { if case .visit(let item) = $0, !isEarlier(item) { item.visit.visibleAt } else { nil } }.max()
        if let last { await app.social.markSeen(upTo: last) }
        await load()
    }

    /// Everything was erased.
    func forget() {
        stops = []
        running = []
        coming = []
        quiet = nil
        today = nil
        candidates = []
        loaded = nil
        sample = Saved()
        defaults.removeObject(forKey: Self.key)
        reminder.forget()
    }

    private func saved(_ app: AppModel) -> Saved {
        app.isDemo ? sample : defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private func save(_ saved: Saved, _ app: AppModel) {
        if app.isDemo { return sample = saved }
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}

extension AppModel {
    /// What a day without news from friends looks back at, the same in the feed,
    /// in today's round and on the widget.
    func lookBack(on day: Date) async -> QuietDay? {
        #if DEBUG
        if QuietDebug.isOn { return await social.quietDay(on: day + QuietDebug.ahead) }
        #endif
        return await social.quietDay(on: day)
    }

    /// The town to propose places in: where the iPhone is, else where the user
    /// was last or lives. `nil` when nobody knows, and then nothing is proposed.
    func surroundings() async -> Surroundings? {
        await loadAtlas()
        let last = try? await journal?.lastVisit(asOf: clock)
        return surroundings(last: last)
    }

    /// The same with the newest visit at hand and the towns read.
    fileprivate func surroundings(last: LastVisit?) -> Surroundings? {
        // The sample person is where the sample says.
        guard !isDemo else { return Surroundings.now(position: nil, last: last, chosen: chosenCity?.town, at: clock, atlas: atlas) }
        return Surroundings.now(
            position: locator.access == .allowed ? locator.lastKnown : nil, last: last, homes: homeTowns.compactMap(atlas.town),
            chosen: chosenTown ?? chosenCity?.town, at: clock, atlas: atlas
        )
    }
}

#if DEBUG
/// `-quietFriends 1`: friends as they look after five days without anything new
/// from them, in today's round and in the widget.
enum QuietDebug {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "quietFriends") }
    static let ahead: TimeInterval = 5 * 86_400
}
#endif
