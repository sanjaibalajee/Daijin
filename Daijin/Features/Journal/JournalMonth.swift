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
    /// Eating-out payments of the month that no visit stands for, newest first.
    var unplaced: [UnplacedPayment] = []
    /// There is a visit before this month to step back to, or a payment that
    /// still looks for its place.
    var hasEarlier = false
    /// The journal has no visit at all.
    var isJournalEmpty = true

    var isEmpty: Bool { rows.isEmpty && unplaced.isEmpty }
    var photoRows: [JournalRow] { rows.filter { $0.visit.moment != nil } }
    var placeCount: Int { Set(rows.compactMap(\.visit.placeID)).count }

    /// "9 visits · 6 places"
    var counts: String {
        let visits = rows.count == 1 ? "1 visit" : "\(rows.count) visits"
        let places = placeCount == 1 ? "1 place" : "\(placeCount) places"
        return placeCount == 0 ? visits : "\(visits) · \(places)"
    }

    /// The month's photos as the viewer pages through them, newest first.
    var viewed: [ViewedPhoto] {
        rows.compactMap { row in
            row.visit.moment.map {
                ViewedPhoto(
                    id: row.id, moment: $0, place: row.placeName, time: row.visit.startedAt, note: row.visit.note,
                    area: row.place?.neighbourhood, amount: payments[row.id]?.besideAPhoto
                )
            }
        }
    }

    /// Two files, two questions: the journal names the visits, the ledger says
    /// what they cost and which payments still look for a place.
    static func load(_ period: SpendingPeriod, journal: JournalStore, ledger: LedgerStore, calendar: Calendar) async throws -> JournalMonth {
        var month = JournalMonth(period: period)
        month.rows = try await journal.journal(in: period.interval, calendar: calendar).flatMap(\.rows)
        month.payments = try await ledger.visitPayments(for: month.rows.map(\.id))
        let oldest = try await journal.visits().last?.startedAt
        month.isJournalEmpty = oldest == nil
        // Oldest first.
        let unlinked = try await ledger.unlinkedEatingOutPayments()
        month.hasEarlier = [oldest, unlinked.first?.occurredAt].contains { $0.map { $0 < period.interval.start } ?? false }

        let waiting = unlinked.filter { period.contains($0.occurredAt) }
        if !waiting.isEmpty {
            // Their amounts are the entries' own, read with the filter Activity uses.
            let filter = LedgerFilter(interval: period.interval, category: .category(SpendingCategory.cafes))
            let entries = try await ledger.activity(matching: filter, calendar: calendar).days.flatMap(\.rows)
            let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            month.unplaced = waiting.reversed().map { UnplacedPayment(payment: $0, entry: byID[$0.entryID]) }
        }
        return month
    }
}

/// An eating-out payment that isn't a visit yet, because nobody said where it was.
struct UnplacedPayment: Identifiable, Equatable {
    var payment: EatingOutPayment
    var entry: EntryRow?

    var id: LedgerEntry.ID { payment.entryID }

    /// Whole rupees, as beside a photo.
    var amount: String? {
        guard let entry else { return nil }
        let rupees = entry.entry.amount.magnitude.wholeRupees
        return entry.isCounted ? rupees : "\(rupees) awaiting"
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
}

#if DEBUG
/// Debug launch arguments for looking at a Journal screen without tapping there:
/// `-journalLayout grid`, `-journalBack 2` (months before now), `-journalVisit "Pasta"`
/// (opens the page of the first visit in that month whose place or note has the
/// text), `-journalSheet recap|photo|payment|place|unplaced`, `-recapPage 3`,
/// `-profilePage stamps|saved`, `-journalEnd 1` (the Journal and a visit's page start at their end).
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
    static var startsAtEnd: Bool { UserDefaults.standard.bool(forKey: "journalEnd") }
}
#endif
