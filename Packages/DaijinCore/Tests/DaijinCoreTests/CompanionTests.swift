import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Who was there (made-up people only)")
struct CompanionTests {
    private func visit(_ store: JournalStore, _ id: String, _ day: Int, at place: Place = Spots.kiosk, with names: [String] = [], photo: Bool = true) async throws {
        try await store.addVisit(
            id: .init(id), at: place.id, startedAt: Fixture.date(day, 13), origin: .photo, moment: photo ? Spots.photo(id, at: Fixture.date(day, 13)) : nil,
            with: names, now: Fixture.now
        )
    }

    private func names(_ store: JournalStore, at id: String) async throws -> [String] { try await store.companions(at: .init(id)).map(\.name) }

    @Test("A typed name is tidied, and one line can name several people", arguments: [
        ("amma", ["Amma"]), ("  Amma ", ["Amma"]), ("AMMA", ["AMMA"]), ("karthik r.", ["Karthik R"]), ("amma, Karthik and appa", ["Amma", "Karthik", "Appa"]),
        ("Amma & amma", ["Amma"]), ("Anand", ["Anand"]), ("", []), (" , ", []), ("anu\nzoë", ["Anu", "Zoë"]), ("அம்மா", ["அம்மா"]),
    ])
    func typed(_ line: String, _ expected: [String]) { #expect(Companion.names(in: line) == expected) }

    @Test("Spelling, spaces and accents don't make two people, and a Tamil name keeps its marks")
    func sameName() {
        #expect(Companion.isSame("amma", "Amma ") && Companion.isSame("Zoë", "ZOE") && Companion.isSame("Karthik R.", "karthik  r"))
        #expect(!Companion.isSame("Amma", "Ammu") && !Companion.isSame("அம்மா", "அம்மி"))
        #expect(Companion.tidy(String(repeating: "a", count: 90))?.count == Companion.longestName)
    }

    @Test("One person under one name, most often first, and nobody left at no visit stays")
    func setting() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "a", 10, with: ["Amma", "karthik"])
        try await visit(store, "b", 11, with: ["amma "])
        try await visit(store, "c", 12)
        try await store.setCompanions(["AMMA", "amma"], at: .init("c"), now: Fixture.now)
        let everyone = try await store.companions()
        #expect(everyone.map(\.name) == ["Amma", "Karthik"] && everyone.map(\.visitCount) == [3, 1])
        #expect(everyone[0].firstVisitAt == Fixture.date(10, 13) && everyone[0].lastVisitAt == Fixture.date(12, 13))
        #expect(try await names(store, at: "a") == ["Amma", "Karthik"])

        try await store.setCompanions(["Amma"], at: .init("a"), now: Fixture.now)
        #expect(try await store.contents().companions.map(\.name) == ["Amma"])
        await #expect(throws: JournalError.visitNotFound) { try await store.setCompanions(["Amma"], at: .init("nowhere")) }
    }

    @Test("Someone's page has the visits with them, the places and since when")
    func page() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "a", 10, with: ["Amma"])
        try await visit(store, "b", 11, at: Spots.garage, with: ["Amma"], photo: false)
        try await visit(store, "c", 12, with: ["Amma", "Karthik"])
        try await visit(store, "d", 13, with: ["Karthik"])
        let amma = try #require(try await store.companions().first { $0.name == "Amma" })
        let page = try #require(try await store.companionPage(amma.id))
        #expect(page.rows.map(\.id.rawValue) == ["c", "b", "a"] && page.firstVisitAt == Fixture.date(10, 13))
        #expect(page.places.map(\.place.id) == [Spots.kiosk.id, Spots.garage.id] && page.places.map(\.visitCount) == [2, 1])
        #expect(try await store.companionPage(.init("nobody")) == nil)
    }

    @Test("Renaming, making two one, and forgetting")
    func changing() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "a", 10, with: ["Karthik"])
        try await visit(store, "b", 11, with: ["Karthi", "Karthik"])
        try await visit(store, "c", 12, with: ["Karthi"])
        func id(_ name: String) async throws -> Companion.ID { try #require(try await store.companions().first { $0.name == name }).id }
        let long = try await id("Karthik"), short = try await id("Karthi")
        await #expect(throws: JournalError.nameTaken) { try await store.renameCompanion(short, to: "karthik") }
        // His own name in another spelling is no clash.
        try await store.renameCompanion(long, to: "KARTHIK")
        try await store.renameCompanion(long, to: " Karthik K ")
        try await store.mergeCompanion(short, into: long)
        #expect(try await store.companions().map(\.visitCount) == [3])
        #expect(try await names(store, at: "b") == ["Karthik K"])
        #expect(try await names(store, at: "c") == ["Karthik K"])
        await #expect(throws: JournalError.companionNotFound) { try await store.mergeCompanion(short, into: long) }

        try await store.forgetCompanion(long)
        #expect(try await store.companions().isEmpty)
        #expect(try await store.visits().count == 3)
        #expect(try await store.contents().company.isEmpty)
    }

    @Test("A deleted visit takes its company off the list, brings it back with Undo, and lets it go once swept")
    func deleting() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "a", 10, with: ["Amma"])
        let undo = try await store.deleteVisit(.init("a"), now: Fixture.now)
        #expect(try await store.companions().isEmpty)
        try await store.undo(undo, now: Fixture.now)
        #expect(try await store.companions().map(\.name) == ["Amma"])
        _ = try await store.deleteVisit(.init("a"), now: Fixture.now)
        _ = try await store.filesToSweep(discardedBefore: Fixture.now)
        #expect(try await store.contents().companions.isEmpty)
    }

    @Test("Export carries them with the visits that are there, and erase leaves none")
    func exportAndErase() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "a", 10, with: ["Amma", "Appa"])
        try await visit(store, "b", 11, with: ["Amma"])
        try await visit(store, "c", 12, with: ["Karthik"])
        _ = try await store.deleteVisit(.init("c"), now: Fixture.now)
        let export = try await store.export(now: Fixture.now)
        #expect(export.companions == [.init(name: "Amma", visitIDs: [.init("a"), .init("b")]), .init(name: "Appa", visitIDs: [.init("a")])])
        #expect(!String(decoding: try export.jsonData(), as: UTF8.self).contains("Karthik"))
        try await store.eraseAllRecords()
        #expect(try await store.contents().isEmpty)
    }

    @Test("A payment's own row that somebody was named at isn't the keeper's to take away, and a photo that takes its place keeps them")
    func keeper() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        #expect(try await journal.rememberShop(MerchantIdentity(name: "Kaapi Kiosk").key, at: Spots.kiosk.id, now: Fixture.now))
        let entry = try await ledger.add(paise: 185_00, merchant: "Kaapi Kiosk", category: SpendingCategory.cafes, at: Fixture.date(15, 13))
        try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now)
        let bare = try #require(try await journal.visits().first)
        try await journal.setCompanions(["Amma"], at: bare.id, now: Fixture.now + 60)
        #expect(try await !(journal.visit(bare.id)?.isUntouched ?? true))

        try await visit(journal, "photo", 15, with: ["Appa"])
        try await JournalKeeper.link(.init("photo"), to: entry, journal: journal, ledger: ledger, now: Fixture.now)
        #expect(try await journal.visits().map(\.id.rawValue) == ["photo"])
        #expect(try await names(journal, at: "photo") == ["Appa", "Amma"])
    }

    @Test("Nothing that leaves the phone, and nothing it is made from, can hold who was there")
    func neverUploaded() async throws {
        let store = try await JournalStore.fixture()
        try await store.addVisit(
            id: .init("a"), at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Filter coffee", origin: .photo, moment: Spots.photo(),
            with: ["Vasantha", "Muthukumar"], now: Fixture.now
        )
        let visit = try #require(try await store.visit(.init("a")))
        #expect(visit.audience == .friends)
        let social = try SocialStore.inMemory(now: Fixture.now)
        try await social.begin(SocialSession(userID: .init(SocialPaths.uuid(named: "asha")), handle: "asha_t", displayName: "Asha"), sharingSince: nil, now: Fixture.now)
        try await social.setJoined(Fixture.now)
        #expect(try await social.queue(visit, at: Spots.kiosk, now: Fixture.now) == .queued)
        let wanted = try #require(try await social.outboxRow(visit.id)).wanted
        // The whole of what is sent, by its keys: a field for them would have to be added here first.
        #expect(try AmountWords.keys(of: wanted).isSubset(of: [
            "id", "place", "visited_at", "note", "photo_path", "thumb_path", "deleted", "provider", "provider_place_id", "name", "lat", "lng", "city",
            "category", "place_label", "audience",
        ]))
        let picture = VisitPicture(place: Spots.kiosk, note: visit.note, area: nil, startedAt: visit.startedAt, calendar: Fixture.calendar)
        let cards = try await store.findable()
        for value in [wanted, visit, Spots.kiosk, picture, cards.visits, cards.places] as [any Encodable] {
            let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            #expect(!text.contains("Vasantha") && !text.contains("Muthukumar"), "\(type(of: value))")
        }
        // Nor does the file friends live in have a place for it.
        let rows = try await social.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND lower(name) LIKE '%companion%'")
        }
        #expect(rows.isEmpty)
    }

    @Test("The sample has people, and none of them reaches the user's own journal")
    func sample() async throws {
        let ledgers = try LedgerVault.inMemory(now: Fixture.now), journals = try JournalVault.inMemory(now: Fixture.now)
        try await journals.loadDemo(alongside: ledgers.demo, now: Fixture.now, calendar: Fixture.calendar)
        let everyone = try await journals.demo.companions()
        #expect(Set(everyone.map(\.name)) == ["Amma", "Appa", "Karthik", "Divya"] && everyone.first?.name == "Amma")
        #expect(try await journals.personal.companions().isEmpty)
        try await journals.clearDemo()
        #expect(try await journals.demo.contents().isEmpty)
    }
}
