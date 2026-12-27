import DaijinCore
import Foundation

/// A year looked back on: what the journal counts, and what eating out cost by
/// the ledger's own total. Read once when the recap opens.
struct RecapYear: Equatable {
    /// "2026"
    var title: String
    var recap: YearRecap
    /// The names of its months, from the first.
    var months: [Month]
    /// Every payment for eating out, with a visit or without. Never leaves this iPhone.
    var spent = SpendingTotal.zero

    /// The trips that began in it, the first of the year first.
    var trips: [TripSpreadContent] = []
    /// Towns away from home, the one last gone to at the end.
    var towns: [Town] = []

    struct Month: Identifiable, Equatable {
        var id: Int
        /// "December"
        var name: String
        /// "D"
        var letter: String
        var visitCount: Int
    }

    /// The pages there is something to say on, in order.
    ///
    /// - Parameter showsCost: Whether the user asked for amounts beside visits.
    func pages(showsCost: Bool) -> [RecapPage] {
        RecapPage.allCases.filter { page in
            switch page {
            case .opening: true
            case .first: recap.first != nil
            case .newPlaces: !recap.newPlaces.isEmpty
            case .returned: recap.returned != nil
            case .home: recap.home != nil
            case .busiest: recap.busiest != nil
            case .dish: recap.dish != nil
            case .wall: !recap.wall.isEmpty
            case .travels: !towns.isEmpty
            case .together: recap.companion != nil
            case .cost: showsCost && (spent.confirmed.minorUnits > 0 || spent.awaiting.minorUnits > 0)
            case .share: recap.visitCount > 0
            // The month's own.
            case .top, .areas, .stamps: false
            }
        }
    }

    /// What goes on the image to share: words and photos, and no place for an amount.
    /// Photos of private visits are left out, but for those the user chose.
    func poster(puttingBack chosen: Set<Visit.ID>) -> RecapPoster.Content {
        let photos = recap.sharePhotos.shared(puttingBack: chosen).map(\.moment)
        let counts = [RecapMonth.count(recap.visitCount, "visit"), RecapMonth.count(recap.placeCount, "place")]
        let grid = RecapPoster.Grid(fitting: photos.count)
        return RecapPoster.Content(
            title: title, counts: counts.joined(separator: " · "),
            photos: grid.map { Self.spread(photos, over: $0.count) } ?? Array(photos.prefix(6)), grid: grid, hasCat: true
        )
    }

    /// So many of the year's photos, from January to December and evenly apart.
    private static func spread(_ photos: [Moment], over count: Int) -> [Moment] {
        let oldestFirst = Array(photos.reversed())
        guard count > 1, oldestFirst.count > count else { return Array(oldestFirst.prefix(count)) }
        return (0..<count).map { oldestFirst[$0 * (oldestFirst.count - 1) / (count - 1)] }
    }

    /// Two files, two questions: the journal counts, the ledger says what it cost.
    static func load(
        containing date: Date, journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue, travels: Travels,
        companions: ((DateInterval) async -> [YearRecap.Companion])? = nil, calendar: Calendar, records: JournalRecords? = nil
    ) async throws -> RecapYear {
        var friends: [YearRecap.Companion] = []
        if let companions, let year = calendar.dateInterval(of: .year, for: date) { friends = await companions(year) }
        let recap = try await journal.yearRecap(containing: date, catalogue: catalogue, companions: friends, calendar: calendar, records: records)
        let months = recap.months.enumerated().map { index, count in
            let start = calendar.date(byAdding: .month, value: index, to: recap.interval.start) ?? recap.interval.start
            return Month(
                id: index, name: start.formatted(.dateTime.month(.wide)), letter: start.formatted(.dateTime.month(.narrow)), visitCount: count
            )
        }
        return RecapYear(
            title: recap.interval.start.formatted(.dateTime.year()), recap: recap, months: months,
            spent: try await ledger.eatingOutSpending(in: recap.interval),
            trips: try await journal.stories(of: travels.trips(beginningIn: recap.interval).reversed(), records: records).map(TripSpreadContent.init),
            towns: travels.away(during: recap.interval).reversed()
        )
    }
}

/// What a recap has read: a month, or a year. Both are pages with a picture to
/// share at the end.
enum RecapStory: Equatable {
    case month(RecapMonth)
    case year(RecapYear)

    func pages(showsCost: Bool) -> [RecapPage] {
        switch self {
        case .month(let month): month.pages(showsCost: showsCost)
        case .year(let year): year.pages(showsCost: showsCost)
        }
    }

    func poster(puttingBack chosen: Set<Visit.ID>) -> RecapPoster.Content {
        switch self {
        case .month(let month): month.poster(puttingBack: chosen)
        case .year(let year): year.poster(puttingBack: chosen)
        }
    }

    /// Photos the picture leaves out until the user puts one back.
    var held: [SharePhoto] {
        switch self {
        case .month(let month): month.sharePhotos.held
        case .year(let year): year.recap.sharePhotos.held
        }
    }

    /// The photo whose colors a page stands in. `nil` for a page about no photo.
    func photo(behind page: RecapPage) -> Moment? {
        switch self {
        case .month(let month):
            switch page {
            case .opening: month.photos.first
            case .newPlaces: month.newPlaces.lazy.compactMap(\.moment).first
            case .top: month.top.lazy.compactMap(\.moment).first
            case .areas: month.photos.last
            default: nil
            }
        case .year(let year):
            switch page {
            case .opening: year.recap.photos.first
            case .first: year.recap.first?.visit.moment
            case .newPlaces: year.recap.newPlaces.lazy.compactMap(\.moment).first
            case .returned: year.recap.returned?.moment
            case .home: year.recap.home?.moment
            case .wall: year.recap.wall.first
            case .travels: year.trips.lazy.compactMap(\.photos.first?.moment).first
            default: nil
            }
        }
    }
}
