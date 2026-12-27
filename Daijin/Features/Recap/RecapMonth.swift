import DaijinCore
import Foundation

/// A month looked back on: what the journal counts, and one figure from the
/// ledger. Read once when the recap opens.
struct RecapMonth: Equatable {
    struct Top: Identifiable, Equatable {
        var place: Place
        var visitCount: Int
        /// The newest photo taken there, this month if there is one.
        var moment: Moment?

        var id: Place.ID { place.id }
    }

    struct Found: Identifiable, Equatable {
        var place: Place
        /// The newest photo taken there this month.
        var moment: Moment?

        var id: Place.ID { place.id }
    }

    struct Area: Identifiable, Equatable {
        var name: String
        var city: City
        var visitCount: Int

        var id: String { "\(city.rawValue).\(name)" }
    }

    struct Earned: Identifiable, Equatable {
        var stamp: Stamp
        var place: Place

        var id: String { stamp.id }
    }

    /// "December", or "December 2025" once it isn't this year.
    var title: String
    /// "December 2026": the share image always says the year.
    var fullTitle: String
    var recap: Recap
    /// Places first visited this month, in the order they were found.
    var newPlaces: [Found] = []
    var top: [Top] = []
    /// Most visited first.
    var areas: [Area] = []
    var stamps: [Earned] = []
    /// Newest first, those of private visits among them. They are for the user's own pages:
    /// the picture to share is made by `poster(puttingBack:)`.
    var sharePhotos: [SharePhoto] = []
    var photos: [Moment] { sharePhotos.map(\.moment) }
    /// What the cat says of it.
    var mood: MonthMood?
    /// What eating out cost, from the ledger's own total. Never leaves this iPhone.
    var spent = SpendingTotal.zero

    /// The pages there is something to say on, in order.
    ///
    /// - Parameter showsCost: Whether the user asked for amounts beside visits.
    func pages(showsCost: Bool) -> [RecapPage] {
        RecapPage.allCases.filter { page in
            switch page {
            case .opening: true
            case .newPlaces: !newPlaces.isEmpty
            case .top: !top.isEmpty
            // One alone is said by every place on the page before.
            case .areas: areas.count > 1
            case .stamps: !stamps.isEmpty
            case .cost: showsCost && (spent.confirmed.minorUnits > 0 || spent.awaiting.minorUnits > 0)
            case .share: recap.visitCount > 0
            // The year's own.
            case .first, .returned, .home, .busiest, .dish, .wall, .travels, .together: false
            }
        }
    }

    /// What goes on the image to share: words and photos, and no place for an amount.
    /// Photos of private visits are left out, but for those the user chose.
    func poster(puttingBack chosen: Set<Visit.ID>) -> RecapPoster.Content {
        var counts = [Self.count(recap.visitCount, "visit"), Self.count(recap.placeCount, "place")]
        if recap.newPlaceCount > 0 { counts.append("\(recap.newPlaceCount) new") }
        return RecapPoster.Content(title: fullTitle, counts: counts.joined(separator: " · "), photos: sharePhotos.shared(puttingBack: chosen).prefix(6).map(\.moment))
    }

    static func count(_ number: Int, _ noun: String) -> String { number == 1 ? "1 \(noun)" : "\(number) \(noun)s" }

    /// Two files, two questions: the journal counts, the ledger says what it cost.
    ///
    /// - Parameter records: Those read already for the same screen.
    static func load(
        containing date: Date, journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue, calendar: Calendar, records: JournalRecords? = nil
    ) async throws -> RecapMonth {
        let recap = try await journal.recap(monthContaining: date, calendar: calendar)
        let known = if let records { records } else { try await journal.records() }
        let rows = try await journal.rows(of: recap.visitIDs, records: known)
        let places = Dictionary(known.places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Newest first, up to the end of the month: what came later is no part of it.
        let visits = known.visits.filter { $0.localStart(in: calendar) < recap.interval.end }
        let ownIDs = Set(recap.visitIDs)
        let earned = Stamp.stamps(from: visits, calendar: calendar).filter { ownIDs.contains($0.visitID) }

        var month = RecapMonth(
            title: SpendingPeriod(.month, containing: date, calendar: calendar).title,
            fullTitle: recap.interval.start.formatted(.dateTime.month(.wide).year()),
            recap: recap
        )
        month.stamps = earned.compactMap { stamp in places[stamp.placeID].map { Earned(stamp: stamp, place: $0) } }
        func newestPhoto(at place: Place.ID) -> Moment? { visits.lazy.filter { $0.placeID == place }.compactMap(\.moment).first }
        // A new place has no visit before this month, so its photo is this month's.
        month.newPlaces = month.stamps.filter { $0.stamp.kind == .firstVisit }.map { Found(place: $0.place, moment: newestPhoto(at: $0.place.id)) }
        month.top = recap.topPlaces.map { Top(place: $0.place, visitCount: $0.visitCount, moment: newestPhoto(at: $0.id)) }
        // The same areas as under Neighbourhoods, which they open.
        let finder = AreaFinder(catalogue: catalogue, places: Array(places.values))
        let byArea = Dictionary(grouping: rows.compactMap { row -> AreaRef? in
            guard let place = row.place, let city = place.city, let name = finder.area(of: place) else { return nil }
            return AreaRef(city: city, name: name)
        }) { $0 }.mapValues(\.count)
        month.areas = byArea.map { Area(name: $0.key.name ?? "", city: $0.key.city, visitCount: $0.value) }
            .sorted { ($1.visitCount, $0.name, $0.id) < ($0.visitCount, $1.name, $1.id) }
        month.sharePhotos = rows.compactMap(\.sharePhoto)
        month.mood = MonthMood(rows, isAway: false)
        month.spent = try await ledger.visitSpending(for: recap.visitIDs)
        return month
    }
}

/// Every page a recap may have, in the order they come. A month and a year each
/// have their own, and leave out those with nothing to say.
enum RecapPage: Int, CaseIterable, Identifiable {
    case opening, first, newPlaces, top, areas, stamps, returned, home, busiest, dish, wall, travels, together, cost, share

    var id: Int { rawValue }

    /// Its own color, for the light behind it.
    var tint: Tint {
        switch self {
        case .opening, .share, .wall: .persimmon
        case .first, .top, .travels: .sea
        case .newPlaces, .home: .leaf
        case .areas, .busiest: .iris
        case .stamps, .returned, .together: .rose
        case .dish, .cost: .honey
        }
    }
}
