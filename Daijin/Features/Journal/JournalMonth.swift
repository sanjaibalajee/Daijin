import DaijinCore
import Foundation

/// What one load of a month found. Replaced as a whole, so a visit never
/// stands beside another ledger's amount or another month's heading.
struct JournalMonth: Equatable {
    var period: SpendingPeriod
    /// Newest first.
    var rows: [JournalRow] = []
    /// The ledger's answer for these visits. A visit nobody paid for isn't in it.
    var payments: [Visit.ID: VisitPayment] = [:]
    /// What these visits cost together, by the ledger's one spending query.
    var spent: SpendingTotal?
    /// Eating-out payments of the month that no visit stands for, newest first.
    var unplaced: [WaitingPayment] = []
    /// There is a visit before this month to step back to, or a payment that
    /// still looks for its place.
    var hasEarlier = false
    /// Photos kept without a place, of any month, newest first.
    var lost: [JournalRow] = []
    /// The year this month is in has visits to look back on.
    var hasYear = false
    /// The year to look back on by itself around its end, when it has visits.
    var offeredYear: DateInterval?
    /// The week's photos on one sheet, on its last evening and the day after.
    var week: WeekSheet?
    /// Trips with a day in this month, newest first, and one that has just ended.
    var trips: [TripLine] = []
    /// The journal has no visit at all.
    var isJournalEmpty = true

    var isEmpty: Bool { rows.isEmpty && unplaced.isEmpty }
    var photoRows: [JournalRow] { rows.filter { $0.visit.moment != nil } }
    var placeCount: Int { Set(rows.compactMap(\.visit.placeID)).count }

    /// "9 visits · 6 places · ₹1,835"
    var counts: [String?] {
        [Counted.visits(rows.count), placeCount == 0 ? nil : Counted.places(placeCount), spent?.besideAPhoto]
    }

    /// The month's photos as the viewer pages through them, newest first.
    var viewed: [ViewedPhoto] { rows.viewed(payments) }

    /// Two files, two questions: the journal names the visits, the ledger says
    /// what they cost and which payments still look for a place.
    static func load(
        _ period: SpendingPeriod, journal: JournalStore, ledger: LedgerStore, travels: Travels, now: Date, calendar: Calendar
    ) async throws -> JournalMonth {
        var month = JournalMonth(period: period)
        month.rows = try await journal.journal(in: period.interval, calendar: calendar).flatMap(\.rows)
        month.payments = try await ledger.visitPayments(for: month.rows.map(\.id))
        month.spent = try await ledger.visitSpending(for: month.rows.map(\.id))
        let visits = try await journal.visits()
        let oldest = visits.last?.startedAt
        month.lost = visits.filter { $0.placeID == nil && $0.moment != nil }.map { JournalRow(visit: $0, place: nil) }
        func hasVisits(_ year: DateInterval) -> Bool { visits.contains { $0.startedAt >= year.start && $0.startedAt < year.end } }
        month.hasYear = calendar.dateInterval(of: .year, for: period.interval.start).map(hasVisits) ?? false
        month.offeredYear = YearRecap.offered(on: now, calendar: calendar).flatMap { hasVisits($0) ? $0 : nil }
        if let week = WeekSheet.offered(on: now, calendar: calendar) { month.week = try await journal.weekSheet(in: week) }
        month.isJournalEmpty = oldest == nil
        month.trips = try await TripLine.lines(in: period, travels: travels, journal: journal, now: now, calendar: calendar)
        // Oldest first.
        let unlinked = try await ledger.unlinkedEatingOutPayments()
        month.hasEarlier = [oldest, unlinked.first?.occurredAt].contains { $0.map { $0 < period.interval.start } ?? false }

        let waiting = unlinked.filter { period.contains($0.occurredAt) }
        month.unplaced = try await ledger.waiting(waiting.reversed())
        return month
    }
}

/// A trip as one line of the month: "Goa, 4 days", "Goa, day 3" while away, and
/// "Goa, 4 days, 12 photos" once back, until it was looked at.
struct TripLine: Identifiable, Equatable {
    var id: Trip.ID
    var words: String

    static func lines(in period: SpendingPeriod, travels: Travels, journal: JournalStore, now: Date, calendar: Calendar) async throws -> [TripLine] {
        var trips = travels.trips(during: period.interval)
        // Home again: it is offered in the month on screen now, even if it ended in the last one.
        let back = period.contains(now) ? travels.justBack(on: now) : nil
        if let back, !trips.contains(where: { $0.id == back.id }) { trips.insert(back, at: 0) }
        guard !trips.isEmpty else { return [] }
        return try await journal.stories(of: trips).compactMap { story in
            let trip = story.trip, isBack = trip.id == back?.id && !story.look.isSeen
            // From last month, and looked at already.
            if !isBack, !trip.stops.contains(where: { period.contains($0.at) }) { return nil }
            var words = [story.name]
            if period.contains(now), !trip.isOver(on: now) {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.start), to: calendar.startOfDay(for: now)).day ?? 0
                words.append("day \(days + 1)")
            } else {
                words.append(TravelWords.days(trip.dayCount))
                if isBack, !story.photos.isEmpty { words.append(TravelWords.photos(story.photos.count)) }
            }
            return TripLine(id: trip.id, words: words.joined(separator: ", "))
        }
    }
}

extension JournalRow {
    var placeName: String { place?.name ?? "Place not known" }
}

/// How the Journal lays a month out.
enum JournalLayout: String {
    case feed, grid

    private static let key = "journalLayout"

    /// As the user last left it. A test ledger always starts as a feed, so one
    /// test's choice never reaches the next.
    static var remembered: JournalLayout {
        get {
            #if DEBUG
            if let asked = JournalDebug.layout { return asked }
            if JournalDebug.isTesting { return .feed }
            #endif
            return UserDefaults.standard.string(forKey: key).flatMap(JournalLayout.init) ?? .feed
        }
        set {
            #if DEBUG
            if JournalDebug.isTesting { return }
            #endif
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }

    /// Everything was erased.
    static func forget() { UserDefaults.standard.removeObject(forKey: key) }
}

#if DEBUG
/// Debug launch arguments for looking at a Journal screen without tapping there:
/// `-journalLayout grid`, `-journalBack 2` (months before now), `-journalVisit "Pasta"`
/// (opens the page of the first visit in that month whose place or note has the
/// text), `-journalSheet recap|year|photo|payment|place|edit|share|removephoto|unplaced|search|week|weekpicture`
/// (`edit` for a place the user added, `week` for the sheet of the last months),
/// `-journalSearch "filter coffee"` (typed already, with `search`), `-recapPage 3`, `-recapCompanion Asha`
/// (a friend for the year's recap), `-profilePage stamps|saved|areas|with`,
/// `-profilePerson Amma` (with `with`, opens that one),
/// `-profileArea Mylapore` (with `areas`, opens that one), `-journalEnd 1` (the Journal, a visit's page and a trip start at their end).
/// The pages of cities and trips are in `TravelDebug`.
enum JournalDebug {
    /// They apply to the first Journal of a launch only.
    static var isSpent = false
    static var isVisitSpent = false
    static var isProfileSpent = false

    static var isTesting: Bool { ProcessInfo.processInfo.environment["DAIJIN_TEST_LEDGER"] != nil }
    static var layout: JournalLayout? { UserDefaults.standard.string(forKey: "journalLayout").flatMap(JournalLayout.init) }
    static var monthsBack: Int { UserDefaults.standard.integer(forKey: "journalBack") }
    static var visit: String? { UserDefaults.standard.string(forKey: "journalVisit") }
    static var sheet: String? { UserDefaults.standard.string(forKey: "journalSheet") }
    static var recapPage: Int { UserDefaults.standard.integer(forKey: "recapPage") }
    static var profilePage: String? { UserDefaults.standard.string(forKey: "profilePage") }
    static var companion: String? { UserDefaults.standard.string(forKey: "recapCompanion") }
    static var search: String? { UserDefaults.standard.string(forKey: "journalSearch") }
    static var person: String? { UserDefaults.standard.string(forKey: "profilePerson") }
    static var area: String? { UserDefaults.standard.string(forKey: "profileArea") }
    static var startsAtEnd: Bool { UserDefaults.standard.bool(forKey: "journalEnd") }
}
#endif
