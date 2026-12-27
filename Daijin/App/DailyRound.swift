import DaijinCore
import Foundation
import Observation

/// What the map has to show today, one stop after another: friends' new
/// visits, a photo from this day in an earlier month, and one place the user
/// hasn't been to, picked by the cat.
///
/// It is over in half a minute and then leaves the map alone until tomorrow.
/// A day nobody looked at is never mentioned.
@Observable
final class DailyRound {
    enum Stop: Identifiable, Equatable {
        case visit(FeedItem)
        case memory(Visit, Place, ago: String)
        case pick(Place)

        var id: String {
            switch self {
            case .visit(let item): "visit.\(item.id.rawValue)"
            case .memory(let visit, _, _): "memory.\(visit.id.rawValue)"
            case .pick(let place): "pick.\(place.id.rawValue)"
            }
        }
    }

    /// What is left of today.
    private(set) var stops: [Stop] = []
    /// The round on screen, which news arriving meanwhile doesn't change.
    private(set) var running: [Stop] = []
    private(set) var index = 0
    /// The newest friend's visit there was when the round began, in it or not.
    @ObservationIgnored private var newestWaiting: Date?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let defaults: UserDefaults
    let reminder: PickReminder
    /// The sample's day, kept only while the app runs.
    @ObservationIgnored private var sample = Saved()

    /// The cat's places for today and the days after it, for the widget.
    private(set) var coming: [(day: Date, place: Place)] = []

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

    // MARK: - What there is

    func load() async {
        guard let app, let journal = app.journal, !app.catalogue.places.isEmpty else { return }
        // Without friends' places the week would lose the days they gave it.
        guard !(app.social.isOffered && app.social.phase == .opening) else { return }
        await app.loadAtlas()
        let now = app.now, calendar = app.calendar
        do {
            let pins = try await journal.mapPins(), visits = try await journal.visits()
            let last = try await journal.lastVisit(asOf: now), closed = Set(try await journal.closedPlaces().map(\.id))
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // A town that was picked has no starter places: there the cat picks from what was saved and what friends shared.
            let town = last?.place.city == nil ? app.chosenTown : nil
            var city: City?
            if town == nil { city = last?.place.city ?? app.chosenCity ?? app.locator.lastKnown.flatMap { City.nearest(to: $0) } ?? City.chennai }
            func isHome(_ spot: Coordinate) -> Bool {
                if let town { app.atlas.town(at: spot)?.id == town.id } else { City.containing(spot) == city }
            }

            // Where the user hasn't been, in the city they are at home in.
            var known: [Place.ID: Place] = [:]
            var candidates: [PickCandidate] = []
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
                if let place = app.social.keepable(spot) { add(place, .friend) }
            }
            for pin in pins { add(pin.place, .saved) }
            for seed in app.catalogue.places where seed.city == city && !seed.isChain && seed.score >= 40 { add(seed.place(now: now), .starter) }

            var saved = saved(app)
            if saved.city != city || saved.town != town?.id {
                saved.plan.startOver()
                saved.city = city
                saved.town = town?.id
            }
            saved.plan.extend(from: candidates, closed: closed, now: now, calendar: calendar)
            save(saved, app)

            let isDone = saved.doneOn.map { calendar.isDate($0, inSameDayAs: now) } ?? false
            let doneUpTo = isDone ? saved.doneUpTo ?? .distantPast : .distantPast
            var stops = app.social.newVisits.filter { $0.visit.visibleAt > doneUpTo }.prefix(Self.mostVisits).map(Stop.visit)
            if !isDone {
                let places = Dictionary(pins.map { ($0.id, $0.place) }, uniquingKeysWith: { first, _ in first })
                if let memory = Self.memory(in: visits, places: places, now: now, calendar: calendar) { stops.append(memory) }
                if let pick = saved.plan.pick(on: now, calendar: calendar).flatMap({ known[$0] }) { stops.append(.pick(pick)) }
            }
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
        newestWaiting = app?.social.newVisits.last?.visit.visibleAt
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
            saved.doneOn = app.now
            saved.doneUpTo = newestWaiting ?? saved.doneUpTo
            save(saved, app)
        }
        stops = reachedEnd ? [] : left
        // Oldest first, so what was seen is everything up to the last one shown.
        let last = seen.compactMap { if case .visit(let item) = $0 { item.visit.visibleAt } else { nil } }.max()
        if let last { await app.social.markSeen(upTo: last) }
        await load()
    }

    /// Everything was erased.
    func forget() {
        stops = []
        running = []
        coming = []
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
