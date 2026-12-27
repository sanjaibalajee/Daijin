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
    /// Every month with a visit in it, or a payment that still looks for its place, newest first.
    var months: [DateInterval] = []
    /// Photos kept without a place, of any month, newest first.
    var lost: [JournalRow] = []
    /// The year this month is in has visits to look back on.
    var hasYear = false
    /// The year to look back on by itself around its end, when it has visits.
    var offeredYear: YearCover?
    /// The photos of the last week that is over, on one sheet.
    var week: WeekSheet?
    /// Trips with a day in this month, newest first, and one that has just ended.
    var trips: [TripLine] = []
    /// The journal has no visit at all.
    var isJournalEmpty = true

    struct YearCover: Equatable {
        var start: Date
        /// Its newest photo.
        var moment: Moment?
    }

    var isEmpty: Bool { rows.isEmpty && unplaced.isEmpty }
    var photoRows: [JournalRow] { rows.filter { $0.visit.moment != nil } }
    var placeCount: Int { Set(rows.compactMap(\.visit.placeID)).count }

    /// The months with something in them on either side of this one.
    var earlier: DateInterval? { months.first { $0.start < period.interval.start } }
    var later: DateInterval? { months.last { $0.start > period.interval.start } }

    /// "9 visits · 6 places · ₹1,835"
    func counts(showsAmounts: Bool) -> [String?] {
        [Counted.visits(rows.count), placeCount == 0 ? nil : Counted.places(placeCount), showsAmounts ? spent?.besideAPhoto : nil]
    }

    /// What a load is made from: every visit and place, read once.
    struct Reading {
        var records: JournalRecords
        var travels: Travels
        /// Oldest first.
        var unlinked: [EatingOutPayment]
        var months: [DateInterval]
    }

    /// Two files, two questions: the journal names the visits, the ledger says
    /// what they cost and which payments still look for a place.
    static func load(
        _ period: SpendingPeriod, from reading: Reading, journal: JournalStore, ledger: LedgerStore, now: Date, calendar: Calendar
    ) async throws -> JournalMonth {
        let visits = reading.records.visits
        var month = JournalMonth(period: period, months: reading.months)
        let ids = visits.filter { period.contains($0.localStart(in: calendar)) }.map(\.id)
        month.rows = try await journal.rows(of: ids, records: reading.records)
        month.payments = try await ledger.visitPayments(for: ids)
        month.spent = try await ledger.visitSpending(for: ids)
        month.lost = visits.filter { $0.placeID == nil && $0.moment != nil }.map { JournalRow(visit: $0, place: nil) }
        func isIn(_ year: DateInterval) -> (Visit) -> Bool {
            { visit in
                let start = visit.localStart(in: calendar)
                return start >= year.start && start < year.end
            }
        }
        month.hasYear = calendar.dateInterval(of: .year, for: period.interval.start).map { visits.contains(where: isIn($0)) } ?? false
        month.offeredYear = YearRecap.offered(on: now, calendar: calendar).flatMap { year in
            let own = visits.filter(isIn(year))
            return own.isEmpty ? nil : YearCover(start: year.start, moment: own.lazy.compactMap(\.moment).first)
        }
        if let week = Self.lastWeek(before: now, calendar: calendar) {
            month.week = try await journal.weekSheet(in: week, calendar: calendar, records: reading.records)
        }
        month.isJournalEmpty = visits.isEmpty
        month.trips = try await TripLine.lines(in: period, reading: reading, journal: journal, now: now, calendar: calendar)
        month.unplaced = try await ledger.waiting(reading.unlinked.filter { period.contains($0.occurredAt) }.reversed())
        return month
    }

    /// The week that ended last. It is new on Sunday evening, and stays until the next one is.
    private static func lastWeek(before now: Date, calendar: Calendar) -> DateInterval? {
        if let week = WeekSheet.offered(on: now, calendar: calendar) { return week }
        let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 12, weekday: 2), matchingPolicy: .nextTime, direction: .backward)
        return monday.flatMap { WeekSheet.offered(on: $0, calendar: calendar) }
    }
}

/// A trip as one print of the month: "Goa", with "4 days", "Day 3" while away, or
/// "12 photos" once back, until it was looked at.
struct TripLine: Identifiable, Equatable {
    var id: Trip.ID
    var name: String
    var detail: String
    var town: Town.ID?
    var moment: Moment?

    static func lines(in period: SpendingPeriod, reading: JournalMonth.Reading, journal: JournalStore, now: Date, calendar: Calendar) async throws -> [TripLine] {
        var trips = reading.travels.trips(during: period.interval)
        // Home again: it is offered in the month on screen now, even if it ended in the last one.
        let back = period.contains(now) ? reading.travels.justBack(on: now) : nil
        if let back, !trips.contains(where: { $0.id == back.id }) { trips.insert(back, at: 0) }
        guard !trips.isEmpty else { return [] }
        return try await journal.stories(of: trips, records: reading.records).compactMap { story in
            let trip = story.trip, isBack = trip.id == back?.id && !story.look.isSeen
            // From last month, and looked at already.
            if !isBack, !trip.stops.contains(where: { period.contains($0.clock) }) { return nil }
            var detail = TravelWords.days(trip.dayCount)
            if period.contains(now), !trip.isOver(on: now) {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.start), to: calendar.startOfDay(for: now)).day ?? 0
                detail = "Day \(days + 1)"
            } else if isBack, !story.photos.isEmpty {
                detail = TravelWords.photos(story.photos.count)
            }
            return TripLine(id: trip.id, name: story.name, detail: detail, town: trip.towns.first?.id, moment: story.cover?.visit.moment)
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
/// text), `-journalSheet recap|year|photo|payment|place|edit|share|removephoto|unplaced|search|week|weekpicture|deleted`
/// (`edit` for a place the user added, `week` for the sheet of the last months, `deleted` for what was deleted),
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
