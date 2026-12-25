import Foundation
import Testing
@testable import DaijinCore

@Suite("Exporting the journal (made-up places only)")
struct JournalExportTests {
    @Test("The copy holds every kept visit, its place and the user's answers, and no deleted visit")
    func exports() async throws {
        let store = try JournalStore.inMemory(now: Fixture.now)
        let kiosk = try await store.upsertPlace(Spots.kiosk)
        let later = try await store.addVisit(
            at: kiosk.id, startedAt: Fixture.date(16, 13), note: "Vada", origin: .photo, moment: Spots.photo("b", at: Fixture.date(16, 13)), now: Fixture.now
        )
        let first = try await store.addVisit(at: kiosk.id, startedAt: Fixture.date(15, 13), origin: .payment, now: Fixture.now)
        let gone = try await store.addVisit(
            at: kiosk.id, startedAt: Fixture.date(14, 13), origin: .photo, moment: Spots.photo("c", at: Fixture.date(14, 13)), now: Fixture.now
        )
        _ = try await store.deleteVisit(gone.id, now: Fixture.now)
        try await store.savePlace(kiosk.id, now: Fixture.now)
        #expect(try await store.rememberShop("kaapi kiosk", at: kiosk.id, now: Fixture.now))

        let export = try await store.export(now: Fixture.now)
        #expect(export.places == [kiosk])
        #expect(export.visits.map(\.id) == [first.id, later.id])
        #expect(export.wantToGo.map(\.placeID) == [kiosk.id])
        #expect(export.shopAnswers.map(\.merchantKey) == ["kaapi kiosk"])
        #expect(export.photoNames == [try #require(later.moment).fileName])

        // It reads back as it was written, and nothing in it could be an amount.
        let data = try export.jsonData()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(JournalExport.self, from: data) == export)
        #expect(AmountWords.found(in: try AmountWords.keys(of: export)).isEmpty)
    }
}
