import Foundation

/// A year looked back on, made of what only a year can say. Each part is `nil`
/// or empty when there is too little to say it, and its page is then left out.
///
/// Counts, places and photos only. What the year cost is asked of the ledger.
public struct YearRecap: Hashable, Sendable {
    /// Someone who was at the same place at the same time, and how often. Handed
    /// in by whoever knows about friends: the journal doesn't.
    public struct Companion: Hashable, Sendable {
        public var name: String
        public var visitCount: Int

        public init(name: String, visitCount: Int) {
            self.name = name
            self.visitCount = visitCount
        }
    }

    public struct Returned: Hashable, Sendable {
        public var place: Place
        public var visitCount: Int
        /// The year's newest photo there.
        public var moment: Moment?
    }

    public struct Found: Identifiable, Hashable, Sendable {
        public var place: Place
        public var moment: Moment?

        public var id: Place.ID { place.id }
    }

    /// The area gone to most.
    public struct Home: Hashable, Sendable {
        public var area: String
        public var city: City
        public var visitCount: Int
        public var placeCount: Int
        public var moment: Moment?
    }

    public struct Dish: Hashable, Sendable {
        public var name: String
        public var visitCount: Int
    }

    /// From here on something is a habit and not chance.
    static let often = 3
    /// So many photos make a wall. The most it holds fills four rows of three.
    static let smallestWall = 6
    public static let largestWall = 12

    public var interval: DateInterval
    public var visitIDs: [Visit.ID]
    public var visitCount: Int { visitIDs.count }
    public var placeCount: Int
    /// Where the year began.
    public var first: JournalRow?
    public var returned: Returned?
    public var home: Home?
    /// Visits of each month, from the year's first.
    public var months: [Int]
    /// The month with more visits than any other, counted from 0.
    public var busiest: Int?
    /// Places never visited before this year, in the order they were found.
    /// Empty when every place is new: the count of places has said that.
    public var newPlaces: [Found]
    public var dish: Dish?
    /// Every photo of the year, newest first, each picture once, and which of
    /// them a picture to share leaves out: see `shared(puttingBack:)`.
    public var sharePhotos: [SharePhoto]
    /// The same photos, for the user's own eyes.
    public var photos: [Moment] { sharePhotos.map(\.moment) }
    /// From January to December, a few of each month and of as many places as
    /// there are.
    public var wall: [Moment]
    public var companion: Companion?

    /// The year to offer by itself: the one ending from 15 December, and the
    /// one just over until 15 January. `nil` the rest of the time.
    public static func offered(on now: Date, calendar: Calendar) -> DateInterval? {
        let day = calendar.dateComponents([.month, .day], from: now)
        switch (day.month, day.day) {
        case (12, let day?) where day >= 15: return calendar.dateInterval(of: .year, for: now)
        case (1, let day?) where day <= 15:
            return calendar.date(byAdding: .year, value: -1, to: now).flatMap { calendar.dateInterval(of: .year, for: $0) }
        default: return nil
        }
    }

    /// - Parameters:
    ///   - visits: Every visit of the journal, also those before the year, which
    ///     say what was new in it. Deleted ones count for nothing.
    ///   - companions: Friends and how often they were at the same table.
    public init(
        year interval: DateInterval, visits: [Visit], places: [Place], catalogue: SeedCatalogue = .empty, companions: [Companion] = [],
        calendar: Calendar
    ) {
        let live = visits.filter { !$0.isDeleted }.sorted { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
        // Oldest first from here on. Half-open, like every period in Daijin.
        let year = live.filter { $0.isIn(interval, by: calendar) }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byPlace = Dictionary(grouping: year.filter { $0.placeID.flatMap { byID[$0] } != nil }) { $0.placeID! }

        self.interval = interval
        visitIDs = year.reversed().map(\.id)
        placeCount = byPlace.count

        // With one visit, the first page is about it already.
        if year.count > 1, let visit = year.first(where: { $0.placeID.flatMap { byID[$0] } != nil }) {
            first = JournalRow(visit: visit, place: visit.placeID.flatMap { byID[$0] })
        }

        // Of two alike, the one visited last.
        let most = byPlace.max { Self.isLess($0.value, $1.value) }
        if let most, most.value.count >= Self.often, let place = byID[most.key] {
            returned = Returned(place: place, visitCount: most.value.count, moment: Self.newestPhoto(most.value))
        }

        let finder = AreaFinder(catalogue: catalogue, places: places)
        struct Area: Hashable {
            var name: String
            var city: City
        }
        var areas: [Area: [Visit]] = [:]
        for (id, visits) in byPlace {
            guard let place = byID[id], let city = place.city, let name = finder.area(of: place) else { continue }
            areas[Area(name: name, city: city), default: []] += visits
        }
        // Somewhere is only home among others.
        if areas.count > 1, let top = areas.max(by: { Self.isLess($0.value, $1.value) }), top.value.count >= Self.often {
            home = Home(
                area: top.key.name, city: top.key.city, visitCount: top.value.count, placeCount: Set(top.value.compactMap(\.placeID)).count,
                moment: Self.newestPhoto(top.value, besides: returned?.moment)
            )
        }

        var months = Array(repeating: 0, count: 12)
        for visit in year {
            let month = calendar.dateComponents([.month], from: interval.start, to: visit.localStart(in: calendar)).month ?? 0
            months[min(max(month, 0), 11)] += 1
        }
        self.months = months
        // One month out of one is no more than the year's own count, and of two alike neither is the busiest.
        let peak = months.max() ?? 0
        if months.count(where: { $0 > 0 }) > 1, peak >= Self.often, months.count(where: { $0 == peak }) == 1 { busiest = months.firstIndex(of: peak) }

        let before = Set(live.filter { $0.localStart(in: calendar) < interval.start }.compactMap(\.placeID))
        let new = byPlace.filter { !before.contains($0.key) }
            .sorted { ($0.value[0].startedAt, $0.key.rawValue) < ($1.value[0].startedAt, $1.key.rawValue) }
            .compactMap { id, visits in byID[id].map { Found(place: $0, moment: Self.newestPhoto(visits)) } }
        newPlaces = new.count < byPlace.count ? new : []

        if let top = JournalStore.dishes(in: year).first, top.visitCount >= Self.often { dish = Dish(name: top.name, visitCount: top.visitCount) }

        var seen: Set<String> = []
        let shots = year.reversed().compactMap { visit in visit.moment.map { (visit: visit, moment: $0) } }.filter { seen.insert($0.moment.fileName).inserted }
        sharePhotos = shots.compactMap { shot in SharePhoto(shot.visit, place: shot.visit.placeID.flatMap { byID[$0]?.name }) }
        wall = Self.wall(of: shots.reversed(), months: calendar)
        companion = companions.filter { $0.visitCount > 1 }.min { ($1.visitCount, $0.name) < ($0.visitCount, $1.name) }
    }

    /// Fewer visits, or as many and longer ago. Visits are oldest first or in
    /// any order: only the newest is looked at.
    private static func isLess(_ one: [Visit], _ other: [Visit]) -> Bool {
        func rank(_ visits: [Visit]) -> (Int, Date, String) {
            let last = visits.max { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
            return (visits.count, last?.startedAt ?? .distantPast, last?.id.rawValue ?? "")
        }
        return rank(one) < rank(other)
    }

    /// Another picture than the page before showed, where there is one.
    private static func newestPhoto(_ visits: [Visit], besides shown: Moment? = nil) -> Moment? {
        let photos = visits.sorted { $0.startedAt > $1.startedAt }.compactMap(\.moment)
        return photos.first { $0.fileName != shown?.fileName } ?? photos.first
    }

    /// The months take turns, each giving the photo of the place seen least so
    /// far, until the wall is full. Whole rows of three, oldest first.
    private static func wall(of shots: [(visit: Visit, moment: Moment)], months calendar: Calendar) -> [Moment] {
        guard shots.count >= smallestWall else { return [] }
        let size = min(largestWall, shots.count / 3 * 3)
        var left = Dictionary(grouping: shots.indices) { calendar.component(.month, from: shots[$0].visit.localStart(in: calendar)) }
        var used: [Place.ID?: Int] = [:], picked: [Int] = []
        while picked.count < size {
            for month in left.keys.sorted() where picked.count < size {
                guard let next = left[month]?.min(by: { (used[shots[$0].visit.placeID] ?? 0, $0) < (used[shots[$1].visit.placeID] ?? 0, $1) }) else { continue }
                left[month]?.removeAll { $0 == next }
                used[shots[next].visit.placeID, default: 0] += 1
                picked.append(next)
            }
        }
        return picked.sorted().map { shots[$0].moment }
    }
}

extension JournalStore {
    /// The year `date` is in.
    public func yearRecap(
        containing date: Date, catalogue: SeedCatalogue, companions: [YearRecap.Companion] = [], calendar: Calendar, records: JournalRecords? = nil
    ) async throws -> YearRecap {
        guard let year = calendar.dateInterval(of: .year, for: date) else { preconditionFailure("Every date belongs to a year") }
        let records = try await known(records)
        return YearRecap(
            year: year, visits: records.visits, places: records.places, catalogue: catalogue, companions: companions, calendar: calendar
        )
    }
}

extension LedgerStore {
    /// What eating out cost in a stretch of time: the same figure as its line
    /// in Money, for the user's own eyes.
    public func eatingOutSpending(in interval: DateInterval) async throws -> SpendingTotal {
        try await spending(matching: LedgerFilter(interval: interval, category: .category(SpendingCategory.cafes)))
    }
}
