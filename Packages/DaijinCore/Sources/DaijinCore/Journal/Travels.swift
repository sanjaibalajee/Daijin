import Foundation

/// One visit, by the user or a friend, as far as travelling is concerned.
public struct TravelStop: Identifiable, Hashable, Sendable {
    /// The visit's identifier.
    public var id: String
    public var at: Date
    /// `at` as the clock there showed it: for the day it was, and for printing.
    public var clock: Date
    public var town: Town?
    /// Where it was, when that is known.
    public var spot: Coordinate?
    /// Alike for two visits at one place.
    public var place: String
    public var hasPhoto: Bool

    /// - Parameter clock: As `Visit.localStart` has it. Left out, it is `at`.
    public init(id: String, at: Date, clock: Date? = nil, town: Town?, spot: Coordinate?, place: String, hasPhoto: Bool) {
        self.id = id
        self.at = at
        self.clock = clock ?? at
        self.town = town
        self.spot = spot
        self.place = place
        self.hasPhoto = hasPhoto
    }

    /// - Parameter city: Where the visit says no more than that.
    public init(id: String, at: Date, clock: Date? = nil, spot: Coordinate?, city: City?, place: String, hasPhoto: Bool, atlas: TownAtlas) {
        self.init(id: id, at: at, clock: clock, town: spot.flatMap(atlas.town(at:)) ?? city?.town, spot: spot ?? city?.centre, place: place, hasPhoto: hasPhoto)
    }
}

/// Some days away from home. Worked out from the visits and never stored, so
/// a visit added late or deleted puts it right by itself.
public struct Trip: Identifiable, Hashable, Sendable {
    /// Each day with a visit.
    public struct Day: Identifiable, Hashable, Sendable {
        /// Its midnight.
        public var date: Date
        /// The first day of the trip is 1. Days without a visit are counted and not listed.
        public var number: Int
        /// In the order they were visited.
        public var towns: [Town]
        /// Oldest first, as the day went.
        public var stops: [TravelStop]

        public var id: Date { date }
    }

    /// The first visit's identifier. A name or cover the user gives hangs on it.
    public var id: String
    /// Each once, the one with the most visits first.
    public var towns: [Town]
    public var days: [Day]
    public var dayCount: Int
    public var placeCount: Int
    /// The newest visit is part of it and home hasn't been seen since.
    public var isOngoing: Bool

    /// Oldest first.
    public var stops: [TravelStop] { days.flatMap(\.stops) }
    /// Both by the clock there.
    public var start: Date { days.first?.stops.first?.clock ?? .distantPast }
    public var end: Date { days.last?.stops.last?.clock ?? .distantPast }
    /// The moments themselves, for telling how long ago.
    var began: Date { days.first?.stops.first?.at ?? .distantPast }
    var ended: Date { days.last?.stops.last?.at ?? .distantPast }

    /// "Goa", "Goa and Hampi", "Goa, Hampi and 2 more"
    public var name: String {
        switch towns.count {
        case 0: "Away"
        case 1: towns[0].name
        case 2: "\(towns[0].name) and \(towns[1].name)"
        default: "\(towns[0].name), \(towns[1].name) and \(towns.count - 2) more"
        }
    }

    /// Whether the other one was in one of the same towns on one of the same days.
    public func meets(_ other: Trip) -> Bool {
        let mine = Set(days.flatMap { day in day.towns.map { Pair(day: day.date, town: $0.id) } })
        return other.days.contains { day in day.towns.contains { mine.contains(Pair(day: day.date, town: $0.id)) } }
    }

    private struct Pair: Hashable {
        var day: Date
        var town: Town.ID
    }
}

/// A town somebody has been to.
public struct TownPage: Identifiable, Hashable, Sendable {
    public var town: Town
    /// Newest first.
    public var stops: [TravelStop]
    public var placeCount: Int
    /// Different days there.
    public var dayCount: Int
    public var isHome: Bool

    public var id: Town.ID { town.id }
    public var visitCount: Int { stops.count }
    /// Both by the clock there.
    public var firstAt: Date { stops.last?.clock ?? .distantPast }
    public var lastAt: Date { stops.first?.clock ?? .distantPast }
}

/// Everywhere somebody has been: their towns, and the trips between.
public struct Travels: Hashable, Sendable {
    /// Without a visit for longer than this, one trip has ended and the next begins.
    static let longestPause: TimeInterval = 5 * 86_400

    /// Where they live. Two for somebody who lives in two.
    public var homes: [Town]
    /// The town of the newest visit first.
    public var towns: [TownPage]
    /// Newest first.
    public var trips: [Trip]
    /// Two-letter codes, in the order they were first visited.
    public var countries: [String]

    public static let none = Travels(homes: [], towns: [], trips: [], countries: [])

    public var away: [TownPage] { towns.filter { !$0.isHome } }
    public var isEmpty: Bool { towns.isEmpty }

    init(homes: [Town], towns: [TownPage], trips: [Trip], countries: [String]) {
        self.homes = homes
        self.towns = towns
        self.trips = trips
        self.countries = countries
    }

    /// - Parameters:
    ///   - chosen: The homes the user named. Empty to work them out.
    public init(stops: [TravelStop], homes chosen: [Town] = [], calendar: Calendar) {
        let stops = stops.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        let homes = chosen.isEmpty ? Self.homes(of: stops, calendar: calendar) : chosen
        let homeIDs = Set(homes.map(\.id))

        var byTown: [Town.ID: (town: Town, stops: [TravelStop])] = [:], countries: [String] = []
        for stop in stops {
            guard let town = stop.town else { continue }
            byTown[town.id, default: (town, [])].stops.append(stop)
            if !countries.contains(town.country) { countries.append(town.country) }
        }
        let towns = byTown.values.map { town, stops in
            TownPage(
                town: town, stops: stops.reversed(), placeCount: Set(stops.map(\.place)).count,
                dayCount: Set(stops.map { calendar.startOfDay(for: $0.clock) }).count, isHome: homeIDs.contains(town.id)
            )
        }
        .sorted { ($1.lastAt, $0.town) < ($0.lastAt, $1.town) }

        // Runs of visits away, each ended by one at home or by a long pause.
        var runs: [[TravelStop]] = [], isAway = false
        for stop in stops {
            // Nobody knows where it was, so it neither begins nor ends a trip.
            guard let town = stop.town else { continue }
            guard !homeIDs.contains(town.id) else { isAway = false; continue }
            if isAway, let last = runs.last?.last, stop.at.timeIntervalSince(last.at) <= Self.longestPause {
                runs[runs.count - 1].append(stop)
            } else {
                runs.append([stop])
            }
            isAway = true
        }
        let trips = runs.indices.reversed().compactMap { index in
            Self.trip(of: runs[index], isOngoing: isAway && index == runs.count - 1, calendar: calendar)
        }
        self.init(homes: homes, towns: towns, trips: trips, countries: countries)
    }

    /// One coffee on the way through is a visit, and no trip.
    private static func trip(of stops: [TravelStop], isOngoing: Bool, calendar: Calendar) -> Trip? {
        guard stops.count > 1, let first = stops.first, let last = stops.last else { return nil }
        let begin = calendar.startOfDay(for: first.clock)
        func number(_ day: Date) -> Int { (calendar.dateComponents([.day], from: begin, to: day).day ?? 0) + 1 }
        let days = Dictionary(grouping: stops) { calendar.startOfDay(for: $0.clock) }.sorted { $0.key < $1.key }.map { date, stops in
            Trip.Day(date: date, number: number(date), towns: ordered(stops.compactMap(\.town)), stops: stops)
        }
        let counts = Dictionary(stops.compactMap(\.town).map { ($0.id, 1) }, uniquingKeysWith: +)
        // As they were reached, where two have as many visits.
        let towns = ordered(stops.compactMap(\.town)).enumerated()
            .sorted { (counts[$1.element.id] ?? 0, $0.offset) < (counts[$0.element.id] ?? 0, $1.offset) }.map(\.element)
        return Trip(
            id: first.id, towns: towns, days: days, dayCount: number(calendar.startOfDay(for: last.clock)),
            placeCount: Set(stops.map(\.place)).count, isOngoing: isOngoing
        )
    }

    private static func ordered(_ towns: [Town]) -> [Town] {
        var seen: Set<Town.ID> = []
        return towns.filter { seen.insert($0.id).inserted }
    }

    /// The town with visits in the most weeks, or on the most days where that is even: ten days
    /// of holiday are two weeks, and a home comes back in every one. And a second one gone back to all the
    /// time: a third as many days, in at least three months.
    static func homes(of stops: [TravelStop], calendar: Calendar) -> [Town] {
        struct Seen {
            var town: Town
            var days: Set<Date> = []
            var weeks: Set<Date> = []
            var months: Set<Date> = []
        }
        var seen: [Town.ID: Seen] = [:]
        for stop in stops {
            guard let town = stop.town else { continue }
            seen[town.id, default: Seen(town: town)].days.insert(calendar.startOfDay(for: stop.clock))
            if let week = calendar.dateInterval(of: .weekOfYear, for: stop.clock)?.start { seen[town.id]?.weeks.insert(week) }
            if let month = calendar.dateInterval(of: .month, for: stop.clock)?.start { seen[town.id]?.months.insert(month) }
        }
        let ranked = seen.values.sorted { ($1.weeks.count, $1.days.count, $0.town) < ($0.weeks.count, $0.days.count, $1.town) }
        guard let first = ranked.first else { return [] }
        guard let second = ranked.dropFirst().first, second.months.count >= 3, second.days.count * 3 >= first.days.count else { return [first.town] }
        return [first.town, second.town]
    }
}

extension JournalStore {
    /// The user's own travels. Only on the phone: a trip is never uploaded.
    public func travels(atlas: TownAtlas, homes: [Town] = [], calendar: Calendar, records: JournalRecords? = nil) async throws -> Travels {
        let records = try await known(records)
        let places = records.placesByID
        let stops = records.visits.filter { !$0.isDeleted }.compactMap { visit -> TravelStop? in
            let place = visit.placeID.flatMap { places[$0] }
            guard let spot = place?.coordinate ?? visit.moment?.coordinate else { return nil }
            return TravelStop(
                id: visit.id.rawValue, at: visit.startedAt, clock: visit.localStart(in: calendar), spot: spot, city: place?.city, place: place?.id.rawValue ?? visit.id.rawValue,
                hasPhoto: visit.moment != nil, atlas: atlas
            )
        }
        // Who lives in Noida isn't away in Delhi.
        var seen: Set<Town.ID> = []
        return Travels(stops: stops, homes: homes.map(atlas.around).filter { seen.insert($0.id).inserted }, calendar: calendar)
    }
}

extension FriendPage {
    /// A friend's travels, from what they shared and nothing else.
    ///
    /// - Parameter spot: Where a starter place is, which only the catalogue knows.
    public func travels(atlas: TownAtlas, calendar: Calendar, spot: (FeedItem) -> Coordinate?) -> Travels {
        Travels(stops: visits.map { item in
            TravelStop(
                id: item.id.rawValue, at: item.visit.visitedAt, spot: item.coordinate ?? spot(item),
                city: item.place.reference.city.flatMap(City.init(rawValue:)), place: item.place.id.rawValue, hasPhoto: item.visit.photoPath != nil,
                atlas: atlas
            )
        }, calendar: calendar)
    }
}
