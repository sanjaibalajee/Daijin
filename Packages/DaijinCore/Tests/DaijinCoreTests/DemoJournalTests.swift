import Foundation
import Testing
@testable import DaijinCore

@Suite("The demo's map and journal")
struct DemoJournalTests {
    /// The pictures the app ships, by the names its asset files have.
    private static let samples: Set<String> = [
        "filter-coffee", "masala-dosa", "idli", "cappuccino", "croissant", "biryani", "pizza", "ice-cream", "cake", "burger",
        "craft-beer", "thali", "pasta", "chai",
    ]

    private func demo() async throws -> (journal: JournalStore, ledger: LedgerStore) {
        let ledger = try LedgerVault.inMemory(now: Fixture.now).demo
        let journal = try await JournalVault.inMemory(now: Fixture.now).loadDemo(alongside: ledger, now: Fixture.now, calendar: Fixture.calendar)
        return (journal, ledger)
    }

    private func page(_ journal: JournalStore, _ key: String) async throws -> PlacePage {
        try #require(try await journal.placePage(DemoJournal.placeID(key)))
    }

    @Test("Seventeen invented places at home and on two trips, forty-eight visits, and two places saved for later")
    func shape() async throws {
        let (journal, _) = try await demo()
        let places = try await journal.places()
        #expect(places.count == 17)
        #expect(places.count { $0.city == .chennai } == 10 && places.count { $0.city == .bengaluru } == 3)
        #expect(Set(places.map(\.name)).count == 17)
        #expect(try await journal.mapPins(in: .chennai).count == 10)
        #expect(try await journal.mapPins(in: .bengaluru).count == 3)

        let visits = try await journal.visits()
        #expect(visits.count == 48)
        #expect(visits.allSatisfy { $0.placeID != nil && !$0.note.isEmpty })
        #expect(visits.count { $0.moment == nil } == 11)
        #expect(try await journal.unplacedVisits().isEmpty)

        let saved = try await journal.savedPlaces()
        #expect(Set(saved.map(\.id)) == [DemoJournal.placeID("taproom"), DemoJournal.placeID("cake")])
        for place in saved { #expect(try await journal.placePage(place.id)?.visits.isEmpty == true) }
        // A bar or a brewery stays with the person who went.
        let brewery = try await page(journal, "brew")
        #expect(brewery.visits.count == 3 && brewery.visits.allSatisfy { $0.audience == .onlyMe })
        #expect(visits.count { $0.audience == .friends } == 45)
    }

    @Test("Every photo is one of the fourteen sample pictures, each of them is used, and none is ever swept")
    func photos() async throws {
        let (journal, _) = try await demo()
        let moments = try await journal.visits().compactMap(\.moment)
        #expect(moments.count == 37)
        #expect(moments.allSatisfy { $0.isSample && $0.fileName == $0.thumbName })
        #expect(Set(moments.map(\.fileName)) == Set(Self.samples.map { "sample-\($0).jpg" }))

        let cup = try #require(try await journal.visit(DemoJournal.visitID("park-cafe-1")))
        _ = try await journal.deleteVisit(cup.id, now: Fixture.now)
        #expect(try await journal.filesToSweep(discardedBefore: .distantFuture).isEmpty)
    }

    @Test("The café visited seven times is a regular's, and the last visit was there")
    func regular() async throws {
        let (journal, ledger) = try await demo()
        let kaapi = try await page(journal, "kaapi")
        #expect(kaapi.place.name == "Kaapi Kadai" && kaapi.visits.count == 7)
        #expect(kaapi.stamps.map(\.kind) == [.firstVisit, .regular])
        #expect(kaapi.stamps.last?.visitID == DemoJournal.visitID("kaapi-5"))
        #expect(kaapi.usual.first == "Filter coffee")
        // Seven visits in, another one brings nothing new.
        #expect(try await journal.stampsEarned(by: DemoJournal.visitID("kaapi-7")).isEmpty)
        #expect(try await ledger.visitSpending(for: kaapi.visitIDs) == SpendingTotal(confirmed: .inr(paise: 575_00), awaiting: .zero))

        let last = try #require(try await journal.lastVisit(asOf: try await ledger.currentDate()))
        #expect(last.place.id == kaapi.place.id && last.visit.id == DemoJournal.visitID("kaapi-7"))
    }

    @Test("Since the demo ledger began, every visit but the one a friend paid for stands on an eating-out payment")
    func payments() async throws {
        let (journal, ledger) = try await demo()
        let visits = try await journal.visits()
        let links = try await ledger.visitLinks()
        #expect(links.count == 26 && Set(links.map(\.entryID)).count == 26)
        let unpaid = Set(visits.map(\.id)).subtracting(links.map(\.visitID))
        let early = unpaid.filter { $0.rawValue.contains(".early-") }
        #expect(early.count == 21 && unpaid.subtracting(early) == [DemoJournal.visitID("poonga-2")])
        // They are all from before the everyday payments behind a visit, and each has its photo.
        let paid = visits.filter { !unpaid.contains($0.id) && !$0.id.rawValue.contains(".early-") }
        #expect(visits.filter { early.contains($0.id) }.allSatisfy { $0.moment != nil && $0.startedAt < paid.last!.startedAt })
        // The weekend in Pondicherry cost something.
        let weekend = ["early-pondy-1", "early-pondy-2"].map(DemoJournal.visitID)
        #expect(try await ledger.visitSpending(for: weekend).confirmed == .inr(paise: 1_280_00))
        #expect(try await journal.visit(DemoJournal.visitID("poonga-2"))?.moment != nil)

        for link in links {
            let entry = try await ledger.entry(link.entryID)
            let visit = try #require(visits.first { $0.id == link.visitID })
            #expect(entry.kind == .purchase && entry.categoryID == SpendingCategory.cafes, "\(link.visitID)")
            // The photo is from the meal, the payment from its end.
            #expect((0...JournalKeeper.joinWindow).contains(entry.occurredAt.timeIntervalSince(visit.startedAt)), "\(link.visitID)")
        }
        let spent = try await ledger.visitSpending(for: visits.map(\.id))
        #expect(spent.confirmed.minorUnits + spent.awaiting.minorUnits == 9_855_00)

        // This week on the map: a chai and a cappuccino.
        let week = try await journal.weekSummary(containing: try await ledger.currentDate(), calendar: Fixture.calendar)
        #expect(Set(week.visitIDs) == [DemoJournal.visitID("kaapi-7"), DemoJournal.visitID("park-cafe-1")])
        let thisWeek = try await ledger.visitSpending(for: week.visitIDs)
        #expect(thisWeek.confirmed.minorUnits + thisWeek.awaiting.minorUnits == 220_00)
    }

    @Test("The demo is the same every time, loading it twice adds nothing, and keeping it in step changes nothing")
    func deterministic() async throws {
        let (journal, ledger) = try await demo()
        let (other, otherLedger) = try await demo()
        let contents = try await journal.contents()
        #expect(try await other.contents() == contents)
        #expect(try await otherLedger.visitLinks() == (try await ledger.visitLinks()))

        try await DemoJournal.seedIfEmpty(journal, ledger: ledger, calendar: Fixture.calendar)
        #expect(try await journal.contents() == contents)
        #expect(try await ledger.visitLinks().count == 26)

        let entries = try await ledger.entryCount()
        #expect(try await JournalKeeper.run(journal: journal, ledger: ledger, now: try await ledger.currentDate()).isEmpty)
        #expect(try await journal.contents() == contents)
        #expect(try await ledger.entryCount() == entries)
    }

    @Test("Visits are tied again when the demo's payments were cleared and loaded by themselves")
    func tiedAgain() async throws {
        let ledgers = try LedgerVault.inMemory(now: Fixture.now), journals = try JournalVault.inMemory(now: Fixture.now)
        try await journals.loadDemo(alongside: ledgers.demo, now: Fixture.now, calendar: Fixture.calendar)
        let contents = try await journals.demo.contents()
        let spent = try await ledgers.demo.visitSpending(for: contents.visits.map(\.id))

        try await ledgers.clearDemo(now: Fixture.now)
        #expect(try await ledgers.demo.visitLinks().isEmpty)
        try await journals.loadDemo(alongside: ledgers.demo, now: Fixture.now, calendar: Fixture.calendar)
        #expect(try await journals.demo.contents() == contents)
        #expect(try await ledgers.demo.visitLinks().count == 26)
        #expect(try await ledgers.demo.visitSpending(for: contents.visits.map(\.id)) == spent)
        // Nothing of it reaches the personal files.
        #expect(try await journals.personal.contents().isEmpty)
        #expect(try await ledgers.personal.entryCount() == 0)
    }

    @Test("No demo visit holds a price")
    func noAmounts() async throws {
        let (journal, _) = try await demo()
        for visit in try await journal.visits() {
            #expect(AmountWords.found(in: try AmountWords.keys(of: visit)).isEmpty)
            #expect(!visit.note.contains("₹") && !visit.note.contains { $0.isNumber })
        }
    }

    @Test("A sample visit that lost its payment is tied again while the others keep theirs")
    func tiedOneByOne() async throws {
        let ledger = try LedgerVault.inMemory(now: Fixture.now).demo
        let vault = try JournalVault.inMemory(now: Fixture.now)
        try await vault.loadDemo(alongside: ledger, now: Fixture.now, calendar: Fixture.calendar)
        func ties() async throws -> [Visit.ID: LedgerEntry.ID] {
            Dictionary(uniqueKeysWithValues: try await ledger.visitLinks().map { ($0.visitID, $0.entryID) })
        }
        let whole = try await ties()
        #expect(whole.count == 26)

        // Stopped part of the way through: most visits tied, three not.
        for visitID in whole.keys.sorted(by: { $0.rawValue < $1.rawValue }).prefix(3) { try await ledger.unlinkVisit(visitID) }
        let journal = try await vault.loadDemo(alongside: ledger, now: Fixture.now, calendar: Fixture.calendar)
        #expect(try await ties() == whole)
        #expect(try await journal.visits().count == 48)
    }

    /// Whatever day of the year the sample is opened on, the year just over or
    /// the one ending has every page.
    @Test("The sample's year is rich enough for every page", arguments: [(2026, 12, 16), (2026, 12, 27), (2027, 1, 2), (2027, 1, 14)])
    func year(_ year: Int, _ month: Int, _ day: Int) async throws {
        let now = Fixture.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 22))!
        let ledger = try LedgerVault.inMemory(now: now).demo
        let journal = try await JournalVault.inMemory(now: now).loadDemo(alongside: ledger, now: now, calendar: Fixture.calendar)
        let clock = try await ledger.currentDate()
        // The sample's own clock may stand a few days back, never more than a week.
        let offered = try #require(YearRecap.offered(on: clock, calendar: Fixture.calendar) ?? Fixture.calendar.dateInterval(of: .year, for: clock))
        let recap = try await journal.yearRecap(containing: offered.start, catalogue: .empty, calendar: Fixture.calendar)
        // In January the last mornings at the café are the new year's already.
        #expect(recap.returned != nil && recap.home != nil)
        if month == 12 { #expect(recap.returned?.place.name == "Kaapi Kadai" && recap.home?.area == "Mylapore") }
        #expect(recap.dish?.name == "Filter coffee")
        #expect(recap.first != nil && recap.busiest != nil)
        #expect(!recap.newPlaces.isEmpty && recap.newPlaces.count < recap.placeCount)
        #expect(recap.wall.count == YearRecap.largestWall && Set(recap.wall.map(\.fileName)).count == recap.wall.count)
        #expect(try await ledger.eatingOutSpending(in: recap.interval).confirmed.minorUnits > 0)
    }
}
