import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("The journal: places, visits, photos and windows (made-up places only)")
struct JournalStoreTests {
    private let calendar = Fixture.calendar

    @discardableResult
    private func visit(
        _ store: JournalStore, _ id: String, at place: Place? = Spots.kiosk, on date: Date = Fixture.date(15, 13), note: String = "",
        photo: String? = nil, origin: Visit.Origin = .photo
    ) async throws -> Visit {
        try await store.addVisit(
            id: .init(id), at: place?.id, startedAt: date, note: note, origin: origin, moment: photo.map { Spots.photo($0, at: date) }, now: date
        )
    }

    // MARK: - No amounts

    @Test("No table in the journal has a column an amount could go in")
    func noAmountColumns() async throws {
        let store = try JournalStore.inMemory(now: Fixture.now)
        let columns = try await store.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").flatMap { table in
                try db.columns(in: table).map { "\(table).\($0.name)" }
            }
        }
        #expect(columns.contains("visit.note") && columns.contains("captureWindow.merchantKey") && columns.count > 40)
        #expect(AmountWords.found(in: columns).isEmpty)
        // The ledger, by contrast, is where amounts live.
        let ledger = try LedgerStore.inMemory(now: Fixture.now)
        let ledgerColumns = try await ledger.writer.read { db in try db.columns(in: "ledgerEntry").map(\.name) + db.columns(in: "visitLink").map(\.name) }
        #expect(AmountWords.found(in: ledgerColumns) == ["amountMinor", "originalAmountMinor"])
    }

    // MARK: - Places

    @Test("A starter place or an Apple place is one place, however often it is found")
    func upsertingPlaces() async throws {
        let store = try JournalStore.inMemory(now: Fixture.now)
        let seed = SeedPlace(id: "che_0007", name: "Kaapi Kiosk", category: .cafe, coordinate: Spots.mylapore, neighbourhood: "Mylapore", city: .chennai)
        let first = try await store.upsertPlace(seed.place(now: Fixture.now))
        var again = Place(name: "Kaapi Kiosk (again)", coordinate: Spots.mylapore, category: .cafe, origin: .seed("che_0007"), createdAt: Fixture.date(20))
        #expect(try await store.upsertPlace(again) == first)

        let apple = Place(name: "My corner bakery", coordinate: Spots.mylapore.moved(north: 300), category: .bakery, origin: .apple, appleID: "I1A2B3C", createdAt: Fixture.now)
        try await store.upsertPlace(apple)
        again = Place(name: "Someone else's name for it", coordinate: Spots.mylapore, category: .other, origin: .apple, appleID: "I1A2B3C", createdAt: Fixture.date(20))
        #expect(try await store.upsertPlace(again) == apple)
        #expect(try await store.places().map(\.name) == ["Kaapi Kiosk", "My corner bakery"])

        // The same identifier is a change to that place.
        var renamed = apple
        renamed.name = "Corner bakery"
        renamed.category = .dessert
        #expect(try await store.upsertPlace(renamed).name == "Corner bakery")
        #expect(try await store.place(apple.id) == renamed)
        #expect(try await store.place(first.id)?.origin == .seed("che_0007"))
        #expect(try await store.places().count == 2)

        // Two places added by hand at the same spot stay two.
        try await store.upsertPlace(Place(name: "Stall", coordinate: Spots.mylapore, category: .other, origin: .manual, createdAt: Fixture.now))
        try await store.upsertPlace(Place(name: "Stall", coordinate: Spots.mylapore, category: .other, origin: .manual, createdAt: Fixture.now))
        #expect(try await store.places().count == 4)
    }

    // MARK: - Visits

    @Test("A visit keeps its place, time, note and photo, and adding it again adds nothing")
    func addingVisits() async throws {
        let store = try await JournalStore.fixture()
        let moment = Spots.photo("v1", where: Spots.mylapore)
        let added = try await store.addVisit(
            id: .init("v1"), at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "  Filter coffee \n", origin: .photo, moment: moment, now: Fixture.now
        )
        #expect(added.note == "Filter coffee" && added.moment == moment && added.audience == .friends && !added.isAudienceChosen)
        #expect(added.createdAt == Fixture.now && added.updatedAt == Fixture.now && !added.isDeleted)
        #expect(try await store.visit(.init("v1")) == added)

        let repeated = try await store.addVisit(id: .init("v1"), at: Spots.tiffin.id, startedAt: Fixture.date(16), note: "Other", origin: .payment, now: Fixture.date(20))
        #expect(repeated == added)
        #expect(try await store.visits().count == 1)

        await #expect(throws: JournalError.placeNotFound) {
            try await store.addVisit(at: .init("nowhere"), startedAt: Fixture.now, origin: .photo, now: Fixture.now)
        }
        // Without a photo and without a place are both fine.
        let bare = try await store.addVisit(at: nil, startedAt: Fixture.date(14), origin: .photo, now: Fixture.now)
        #expect(bare.moment == nil && bare.placeID == nil && bare.audience == .onlyMe)
        #expect(try await store.unplacedVisits().map(\.id) == [bare.id])
    }

    @Test("Who sees a visit follows the kind of place until the user chooses")
    func audience() async throws {
        let store = try await JournalStore.fixture()
        #expect(try await visit(store, "cafe", at: Spots.kiosk).audience == .friends)
        #expect(try await visit(store, "beer", at: Spots.brewery).audience == .onlyMe)
        let shared = try await store.addVisit(at: Spots.brewery.id, startedAt: Fixture.now, origin: .photo, audience: .friends, now: Fixture.now)
        #expect(shared.audience == .friends && shared.isAudienceChosen)

        // Placing an unplaced visit, and moving one, takes the new place's default.
        let unplaced = try await visit(store, "unplaced", at: nil)
        #expect(unplaced.audience == .onlyMe)
        #expect(try await store.setPlace(Spots.kiosk.id, for: unplaced.id, now: Fixture.now).audience == .friends)
        #expect(try await store.setPlace(Spots.brewery.id, for: unplaced.id, now: Fixture.now).audience == .onlyMe)
        #expect(try await store.setPlace(nil, for: unplaced.id, now: Fixture.now).placeID == nil)

        // Once chosen, it stays.
        let mine = try await store.setAudience(.onlyMe, for: .init("cafe"), now: Fixture.date(16))
        #expect(mine.audience == .onlyMe && mine.isAudienceChosen && mine.updatedAt == Fixture.date(16))
        #expect(try await store.setPlace(Spots.tiffin.id, for: .init("cafe"), now: Fixture.now).audience == .onlyMe)
        #expect(try await store.setPlace(Spots.kiosk.id, for: shared.id, now: Fixture.now).audience == .friends)
        await #expect(throws: JournalError.placeNotFound) { try await store.setPlace(.init("nowhere"), for: .init("cafe"), now: Fixture.now) }
        #expect(try await store.visit(.init("cafe"))?.placeID == Spots.tiffin.id)
    }

    @Test("What you had can be written and rewritten")
    func notes() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "v1")
        let noted = try await store.setNote(" Masala dosa ", for: .init("v1"), now: Fixture.date(16))
        #expect(noted.note == "Masala dosa" && noted.updatedAt == Fixture.date(16) && noted.createdAt == Fixture.date(15, 13))
        #expect(try await store.setNote("", for: .init("v1"), now: Fixture.now).note.isEmpty)
        await #expect(throws: JournalError.visitNotFound) { try await store.setNote("x", for: .init("missing"), now: Fixture.now) }
    }

    // MARK: - Photos and files

    @Test("A photo can be attached later or replaced, and the files left behind are queued")
    func photos() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "paid", origin: .payment)
        let first = Spots.photo("a", at: Fixture.date(15, 13, 5))
        #expect(try await store.setMoment(first, for: .init("paid"), now: Fixture.date(15, 13, 5)).moment == first)
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture).isEmpty)
        #expect(try await store.visit(.init("paid"))?.origin == .payment, "It is still the payment's visit")

        // A retake under the same names leaves nothing behind.
        var retake = first
        retake.byteCount = 398_000
        retake.lens = .front
        #expect(try await store.setMoment(retake, for: .init("paid"), now: Fixture.date(15, 13, 6)).moment == retake)
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture).isEmpty)

        let second = Spots.photo("b", at: Fixture.date(15, 13, 7))
        try await store.setMoment(second, for: .init("paid"), now: Fixture.date(15, 13, 7))
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture) == ["a.heic", "a.thumb.heic"])
        // Not yet, for a sweep that leaves the last minute alone.
        #expect(try await store.filesToSweep(discardedBefore: Fixture.date(15, 13, 6)).isEmpty)

        try await store.didSweep(["a.heic", "a.thumb.heic"])
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture).isEmpty)
        #expect(try await store.visit(.init("paid"))?.moment == second)
    }

    @Test("A demo photo ships with the app and is never queued for sweeping")
    func samplePhotos() async throws {
        let store = try await JournalStore.fixture(kind: .demo)
        var sample = Spots.photo()
        sample.fileName = "sample-chai.jpg"
        sample.thumbName = "sample-chai.jpg"
        #expect(sample.isSample && !Spots.photo().isSample)
        let added = try await store.addVisit(id: .init("s"), at: Spots.kiosk.id, startedAt: Fixture.now, origin: .photo, moment: sample, now: Fixture.now)
        try await store.setMoment(Spots.photo("mine"), for: added.id, now: Fixture.now)
        _ = try await store.deleteVisit(added.id, now: Fixture.now)
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture) == ["mine.heic", "mine.thumb.heic"])
    }

    // MARK: - Delete and undo

    @Test("A deleted visit leaves every screen, and undo brings it back with its photo")
    func deleteAndUndo() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "keep", on: Fixture.date(14, 9), photo: "keep")
        let gone = try await visit(store, "gone", on: Fixture.date(15, 13), note: "Idli", photo: "gone")
        let before = try await store.contents()

        let undo = try await store.deleteVisit(gone.id, now: Fixture.date(15, 14))
        #expect(undo.visitID == gone.id)
        #expect(try await store.visits().map(\.id.rawValue) == ["keep"])
        #expect(try await store.mapPins().first?.visitCount == 1)
        #expect(try await store.placePage(Spots.kiosk.id)?.visits.count == 1)
        #expect(try await store.journal(monthContaining: Fixture.now, calendar: calendar).flatMap(\.rows).count == 1)
        #expect(try await store.lastVisit()?.visit.id.rawValue == "keep")
        #expect(try await store.visit(gone.id)?.isDeleted == true, "The row waits for the sweep and for undo")
        #expect(try await store.contents().discarded.map(\.name) == ["gone.heic", "gone.thumb.heic"])
        // A sweep that leaves the last hour alone leaves the undo alone too.
        #expect(try await store.filesToSweep(discardedBefore: Fixture.date(15, 13)).isEmpty)
        await #expect(throws: JournalError.visitNotFound) { try await store.deleteVisit(gone.id, now: Fixture.now) }
        await #expect(throws: JournalError.visitNotFound) { try await store.setNote("x", for: gone.id, now: Fixture.now) }

        try await store.undo(undo, now: Fixture.date(15, 13))
        #expect(try await store.contents() == before)
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture).isEmpty)
        await #expect(throws: JournalError.changedSinceUndo) { try await store.undo(undo) }
    }

    @Test("Undo works with a real clock, which is finer than what the file keeps")
    func undoWithARealClock() async throws {
        let store = try await JournalStore.fixture()
        let gone = try await visit(store, "gone", photo: "gone")
        // As `Date.now` reads: a fraction of a millisecond past the second.
        let moment = Fixture.date(15, 14).addingTimeInterval(0.123_456_7)
        #expect(moment.timeIntervalSinceReferenceDate != (moment.timeIntervalSinceReferenceDate * 1_000).rounded() / 1_000)
        let undo = try await store.deleteVisit(gone.id, now: moment)
        #expect(try await store.visits().isEmpty)
        try await store.undo(undo, now: moment + 2.000_4)
        #expect(try await store.visits().map(\.id) == [gone.id])
        #expect(try await store.visit(gone.id)?.moment?.fileName == "gone.heic")
        #expect(try await store.contents().discarded.isEmpty)
        await #expect(throws: JournalError.changedSinceUndo) { try await store.undo(undo) }
    }

    @Test("Handing files out for sweeping ends the undo in the same step, so no visit comes back pointing at a removed file")
    func undoEndsAtTheSweep() async throws {
        let store = try await JournalStore.fixture()
        let gone = try await visit(store, "gone", note: "Idli", photo: "gone")
        let plain = try await visit(store, "plain", on: Fixture.date(14, 9), origin: .payment)
        let late = try await visit(store, "late", on: Fixture.date(16, 9), photo: "late")
        let first = try await store.deleteVisit(gone.id, now: Fixture.date(15, 14))
        try await store.undo(first, now: Fixture.date(15, 14))
        let second = try await store.deleteVisit(gone.id, now: Fixture.date(15, 15))
        await #expect(throws: JournalError.changedSinceUndo) { try await store.undo(first) }
        let third = try await store.deleteVisit(plain.id, now: Fixture.date(15, 16))
        // Deleted after the moment the sweep reaches back to.
        let fourth = try await store.deleteVisit(late.id, now: Fixture.date(16, 13))

        let names = try await store.filesToSweep(discardedBefore: Fixture.date(16))
        #expect(names == ["gone.heic", "gone.thumb.heic"])
        // The files may be gone from here on, before `didSweep` is ever called.
        await #expect(throws: JournalError.changedSinceUndo) { try await store.undo(second, now: Fixture.date(16)) }
        // A delete that old is final with or without a photo.
        await #expect(throws: JournalError.changedSinceUndo) { try await store.undo(third, now: Fixture.date(16)) }
        let row = try #require(try await store.visit(gone.id))
        #expect(row.isDeleted && row.moment == nil && row.note == "Idli")
        for visit in try await store.contents().visits where !visit.isDeleted {
            #expect(visit.moment.map { !names.contains($0.fileName) && !names.contains($0.thumbName) } != false)
        }

        // Stopped before the files were removed: they are named again.
        #expect(try await store.filesToSweep(discardedBefore: Fixture.date(16)) == names)
        try await store.didSweep(names)
        #expect(try await store.filesToSweep(discardedBefore: Fixture.date(16)).isEmpty)

        // The newer delete is untouched by all this.
        try await store.undo(fourth, now: Fixture.date(16, 14))
        #expect(try await store.visit(late.id)?.moment?.fileName == "late.heic")
        #expect(try await store.contents().discarded.isEmpty)
        await #expect(throws: JournalError.visitNotFound) { try await store.deleteVisit(.init("never"), now: Fixture.now) }
    }

    @Test("Erasing names the photo files its rows referred to, in the same step, and never a sample picture")
    func erasingNamesFiles() async throws {
        let store = try await JournalStore.fixture(kind: .demo)
        var sample = Spots.photo()
        sample.fileName = "sample-chai.jpg"
        sample.thumbName = "sample-chai.jpg"
        try await store.addVisit(id: .init("s"), at: Spots.kiosk.id, startedAt: Fixture.now, origin: .photo, moment: sample, now: Fixture.now)
        try await visit(store, "kept", photo: "kept")
        try await visit(store, "retaken", photo: "old")
        try await store.setMoment(Spots.photo("new"), for: .init("retaken"), now: Fixture.now)
        try await visit(store, "gone", photo: "gone")
        _ = try await store.deleteVisit(.init("gone"), now: Fixture.now)

        let names = try await store.eraseAllRecords()
        #expect(names == ["gone", "kept", "new", "old"].flatMap { ["\($0).heic", "\($0).thumb.heic"] })
        #expect(try await store.contents().isEmpty)
        #expect(try await store.eraseAllRecords().isEmpty)
    }

    // MARK: - Saved places and remembered shops

    @Test("Places can be saved for later and taken off the list")
    func saved() async throws {
        let store = try await JournalStore.fixture()
        try await store.savePlace(Spots.brewery.id, now: Fixture.date(10))
        try await store.savePlace(Spots.garage.id, now: Fixture.date(12))
        try await store.savePlace(Spots.brewery.id, now: Fixture.date(14))
        #expect(try await store.savedPlaces().map(\.id) == [Spots.garage.id, Spots.brewery.id])
        #expect(try await store.placePage(Spots.brewery.id)?.isSaved == true)
        try await store.unsavePlace(Spots.brewery.id)
        try await store.unsavePlace(Spots.brewery.id)
        #expect(try await store.savedPlaces().map(\.id) == [Spots.garage.id])
        await #expect(throws: JournalError.placeNotFound) { try await store.savePlace(.init("nowhere"), now: Fixture.now) }
    }

    @Test("An answer to \"which place is this shop?\" is kept for each place given, and never for a payment gateway")
    func rememberedShops() async throws {
        let store = try await JournalStore.fixture()
        let key = MerchantIdentity(name: "SRI VELAN ENTERPRISES PVT LTD").key
        #expect(try await store.rememberShop(key, at: Spots.kiosk.id, now: Fixture.date(10)))
        try await store.rememberShop("hop yard", at: Spots.brewery.id, now: Fixture.date(10))
        // The same company runs a second place. One answer doesn't erase the other.
        try await store.rememberShop(key, at: Spots.tiffin.id, now: Fixture.date(12))
        try await store.rememberShop(key, at: Spots.kiosk.id, now: Fixture.date(13))
        // Nothing is remembered for no shop at all, or for a gateway that stands for many.
        #expect(try await store.rememberShop("", at: Spots.kiosk.id, now: Fixture.date(12)) == false)
        #expect(try await store.rememberShop(MerchantIdentity(name: "Razorpay").key, at: Spots.kiosk.id, now: Fixture.date(12)) == false)
        #expect(try await store.rememberShop("paytm", at: Spots.kiosk.id, now: Fixture.date(12)) == false)

        let shops = try await store.rememberedShops()
        #expect(shops.merchantKeys == ["hop yard", "sri velan enterprises"])
        #expect(shops.places(for: key) == [Spots.tiffin.id, Spots.kiosk.id])
        #expect(shops.places(for: "hop yard") == [Spots.brewery.id] && shops.places(for: "razorpay").isEmpty)
        #expect(shops == ["hop yard": Spots.brewery.id, key: Spots.tiffin.id, key: Spots.kiosk.id])

        // A correction: the wrong place is forgotten, the right one stays.
        try await store.forgetShop(key, at: Spots.kiosk.id)
        #expect(try await store.rememberedShops() == ["hop yard": Spots.brewery.id, key: Spots.tiffin.id])
        try await store.forgetShop("hop yard")
        #expect(try await store.rememberedShops().merchantKeys == ["sri velan enterprises"])
        await #expect(throws: JournalError.placeNotFound) { try await store.rememberShop("x", at: .init("nowhere"), now: Fixture.now) }
    }

    // MARK: - Capture windows

    @Test("A payment opens a window and asks once, however often and by whomever it is reported")
    func openingWindows() async throws {
        let store = try await JournalStore.fixture()
        let paid = Fixture.date(15, 13)
        let tap = CaptureWindow(sourceItemID: "tap-1", openedAt: paid, coordinate: Spots.mylapore, accuracy: 30, merchantKey: "kaapi kiosk")
        #expect(try await store.openWindow(tap, now: paid + 5) == WindowOpening(window: tap, shouldPrompt: true))
        let replay = try await store.openWindow(CaptureWindow(sourceItemID: "tap-1", openedAt: paid + 600), now: paid + 10)
        #expect(replay == WindowOpening(window: tap, shouldPrompt: false), "A replay changes nothing")

        // The bank's message about the same payment, with the city added to the name.
        let message = CaptureWindow(sourceItemID: "sms-1", openedAt: paid + 40, merchantKey: "kaapi kiosk mylapore")
        #expect(try await store.openWindow(message, now: paid + 45) == WindowOpening(window: tap, shouldPrompt: false))
        #expect(try await store.openWindow(message, now: paid + 50) == WindowOpening(window: tap, shouldPrompt: false))
        // And an email that names no shop.
        #expect(try await store.openWindow(CaptureWindow(sourceItemID: "mail-1", openedAt: paid + 90), now: paid + 95).shouldPrompt == false)
        #expect(try await store.window("sms-1") == nil)
        #expect(try await store.openWindows(at: paid + 100) == [tap])

        // Another shop a minute later is another payment, with a window of its own.
        let other = CaptureWindow(sourceItemID: "tap-2", openedAt: paid + 60, merchantKey: "mango tree")
        #expect(try await store.openWindow(other, now: paid + 61) == WindowOpening(window: other, shouldPrompt: true))
        #expect(try await store.window("tap-1")?.merchantKey == "kaapi kiosk")
        // So is the same shop ten minutes later.
        let later = CaptureWindow(sourceItemID: "tap-3", openedAt: paid + 600, merchantKey: "kaapi kiosk")
        #expect(try await store.openWindow(later, now: paid + 601).shouldPrompt)
        #expect(try await store.openWindows(at: paid + 700).map(\.sourceItemID) == ["tap-3", "tap-2", "tap-1"])
        #expect(try await store.openWindows(at: paid + 30 * 60).map(\.sourceItemID) == ["tap-3", "tap-2"])
        #expect(try await store.openWindows(at: paid + 3_600).isEmpty)

        // A message read after its half hour opens no prompt.
        let stale = CaptureWindow(sourceItemID: "mail-9", openedAt: paid + 7_200, merchantKey: "hop yard")
        #expect(try await store.openWindow(stale, now: paid + 7_200 + CaptureWindow.length) == WindowOpening(window: stale, shouldPrompt: false))
    }

    @Test("A message about a tap that named no shop doesn't ask again, and its shop isn't written onto the tap's window")
    func keylessTap() async throws {
        let store = try await JournalStore.fixture()
        let paid = Fixture.date(15, 13)
        let tap = CaptureWindow(sourceItemID: "tap-1", openedAt: paid)
        #expect(try await store.openWindow(tap, now: paid + 1).shouldPrompt)
        // It may be the bank's word about the tap, or a subscription that renewed just then.
        let message = try await store.openWindow(CaptureWindow(sourceItemID: "sms-1", openedAt: paid + 40, merchantKey: "streamflix"), now: paid + 41)
        #expect(message == WindowOpening(window: tap, shouldPrompt: false))
        #expect(try await store.window("tap-1")?.merchantKey == nil)

        // Where the tap was is worth keeping when the message's window came first.
        let first = CaptureWindow(sourceItemID: "sms-2", openedAt: paid + 3_600, merchantKey: "mango tree")
        try await store.openWindow(first, now: paid + 3_601)
        let located = try await store.openWindow(
            CaptureWindow(sourceItemID: "tap-2", openedAt: paid + 3_630, coordinate: Spots.mylapore, accuracy: 20), now: paid + 3_631
        )
        #expect(!located.shouldPrompt && located.window.sourceItemID == "sms-2" && located.window.merchantKey == "mango tree")
        #expect(located.window.coordinate == Spots.mylapore && located.window.accuracy == 20)
    }

    @Test("The bank's message after the photo was taken, or after the prompt was sent away, opens nothing")
    func usedWindowsStillAnswer() async throws {
        let store = try await JournalStore.fixture()
        let paid = Fixture.date(15, 13)
        try await store.openWindow(CaptureWindow(sourceItemID: "tap-1", openedAt: paid, merchantKey: "kaapi kiosk"), now: paid)
        // A quick photo, twenty seconds after the tap.
        let shot = try await store.addVisit(
            id: .init("v1"), at: Spots.kiosk.id, startedAt: paid + 20, origin: .photo, moment: Spots.photo(at: paid + 20), window: "tap-1", now: paid + 20
        )
        let message = try await store.openWindow(CaptureWindow(sourceItemID: "sms-1", openedAt: paid + 40, merchantKey: "kaapi kiosk"), now: paid + 41)
        #expect(!message.shouldPrompt && message.window.sourceItemID == "tap-1" && message.window.visitID == shot.id)
        #expect(try await store.openWindows(at: paid + 60).isEmpty)

        try await store.openWindow(CaptureWindow(sourceItemID: "tap-2", openedAt: paid + 600, merchantKey: "mango tree"), now: paid + 600)
        try await store.closeWindow("tap-2", now: paid + 620)
        // The bank cut the name short.
        let second = try await store.openWindow(CaptureWindow(sourceItemID: "sms-2", openedAt: paid + 640, merchantKey: "mango tree t"), now: paid + 641)
        #expect(!second.shouldPrompt && second.window.sourceItemID == "tap-2" && second.window.closedAt == paid + 620)
        #expect(try await store.openWindows(at: paid + 650).isEmpty)
        #expect(try await store.contents().windows.map(\.sourceItemID) == ["tap-1", "tap-2"])
    }

    @Test("Two names are one shop when the bank cut one short or added to it, and not when they share a common word", arguments: [
        ("kaapi kiosk", "kaapi kiosk", true), ("mango tree t", "mango tree tiffin room", true), ("mango tree", "mango tree restaurant", true),
        ("third wave coffee", "third wave coffee bengaluru", true), ("third wave coffee", "blue tokai coffee", false),
        ("kaapi kiosk", "sri velan enterprises", false), ("hop yard", "mango tree", false),
    ])
    func sameShop(key: String, other: String, expected: Bool) {
        #expect(CaptureWindow.isSameShop(key, other) == expected)
        #expect(CaptureWindow.isSameShop(other, key) == expected)
    }

    @Test("A window closes when its photo is taken or the user sends it away")
    func usingWindows() async throws {
        let store = try await JournalStore.fixture()
        let paid = Fixture.date(15, 13)
        try await store.openWindow(CaptureWindow(sourceItemID: "tap-1", openedAt: paid))
        try await store.openWindow(CaptureWindow(sourceItemID: "tap-2", openedAt: paid + 600))

        let shot = try await store.addVisit(
            id: .init("v1"), at: Spots.kiosk.id, startedAt: paid, origin: .photo, moment: Spots.photo(at: paid + 90), window: "tap-1", now: paid + 90
        )
        #expect(try await store.window("tap-1")?.visitID == shot.id)
        #expect(try await store.openWindows(at: paid + 700).map(\.sourceItemID) == ["tap-2"])
        #expect(try await store.windowsAwaitingLink().map(\.sourceItemID) == ["tap-1"])
        // A window is used once.
        try await store.addVisit(id: .init("v2"), at: Spots.kiosk.id, startedAt: paid, origin: .photo, window: "tap-1", now: paid + 120)
        #expect(try await store.window("tap-1")?.visitID == shot.id)

        try await store.closeWindow("tap-2", now: paid + 720)
        #expect(try await store.window("tap-2")?.closedAt == paid + 720)
        #expect(try await store.openWindows(at: paid + 730).isEmpty)
        #expect(try await store.windowsAwaitingLink().map(\.sourceItemID) == ["tap-1"])

        try await store.markWindowLinked("tap-1", now: paid + 900)
        #expect(try await store.windowsAwaitingLink().isEmpty)
        try await store.noteWhere(Spots.kiosk.coordinate, accuracy: 20, forWindow: "tap-2")
        try await store.forgetTapSpots(openedBefore: paid)
        #expect(try await store.window("tap-2")?.coordinate != nil)
        try await store.forgetTapSpots(openedBefore: paid + 86_400)
        let forgotten = try #require(try await store.window("tap-2"))
        #expect(forgotten.coordinate == nil && forgotten.accuracy == nil)
        try await store.pruneWindows(openedBefore: paid + 30)
        #expect(try await store.window("tap-1") == nil)
        #expect(try await store.window("tap-2") != nil)
        #expect(try await store.visit(shot.id) != nil, "The visit outlives its window")
    }

    // MARK: - Map

    @Test("The map shows visited and saved places with their newest photo")
    func mapPins() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "k1", at: Spots.kiosk, on: Fixture.date(10, 9), photo: "k1")
        try await visit(store, "k2", at: Spots.kiosk, on: Fixture.date(12, 9), photo: "k2")
        try await visit(store, "k3", at: Spots.kiosk, on: Fixture.date(14, 9), origin: .payment)
        try await visit(store, "t1", at: Spots.tiffin, on: Fixture.date(15, 13), origin: .payment)
        try await visit(store, "g1", at: Spots.garage, on: Fixture.date(9, 20), photo: "g1")
        try await visit(store, "nowhere", at: nil, on: Fixture.date(16), photo: "n1")
        try await store.savePlace(Spots.brewery.id, now: Fixture.now)
        try await store.savePlace(Spots.kiosk.id, now: Fixture.now)

        let pins = try await store.mapPins()
        #expect(pins.map(\.id) == [Spots.tiffin.id, Spots.kiosk.id, Spots.garage.id, Spots.brewery.id])
        let kiosk = try #require(pins.first { $0.id == Spots.kiosk.id })
        #expect(kiosk.visitCount == 3 && kiosk.lastVisitAt == Fixture.date(14, 9) && kiosk.thumbName == "k2.thumb.heic")
        #expect(kiosk.isSaved && !kiosk.hasOnlyUnphotographedVisits)
        let tiffin = try #require(pins.first)
        #expect(tiffin.visitCount == 1 && tiffin.thumbName == nil && tiffin.hasOnlyUnphotographedVisits && !tiffin.isSaved)
        let brewery = try #require(pins.last)
        #expect(brewery.visitCount == 0 && brewery.lastVisitAt == nil && brewery.isSaved && !brewery.hasOnlyUnphotographedVisits)

        #expect(try await store.mapPins(in: .chennai).map(\.id) == [Spots.tiffin.id, Spots.kiosk.id, Spots.brewery.id])
        #expect(try await store.mapPins(in: .bengaluru).map(\.id) == [Spots.garage.id])

        // A place neither visited nor saved any more is off the map.
        _ = try await store.deleteVisit(.init("g1"), now: Fixture.now)
        try await store.unsavePlace(Spots.brewery.id)
        #expect(try await store.mapPins().map(\.id) == [Spots.tiffin.id, Spots.kiosk.id])
    }

    // MARK: - Place page

    @Test("A place's page has its visits newest first, the first visit, the usual and the stamps")
    func placePage() async throws {
        let store = try await JournalStore.fixture()
        let notes = ["Filter coffee", "Filter coffee, idli", "filter coffee & Masala dosa", "Idli and vada", "Filter Coffee", ""]
        for (index, note) in notes.enumerated() {
            try await visit(store, "k\(index + 1)", on: Fixture.date(index + 1, 9), note: note, photo: index.isMultiple(of: 2) ? "k\(index + 1)" : nil)
        }
        try await visit(store, "elsewhere", at: Spots.tiffin, on: Fixture.date(3, 13), note: "Mini meals")

        let page = try #require(try await store.placePage(Spots.kiosk.id))
        #expect(page.place == Spots.kiosk && !page.isSaved)
        #expect(page.visits.map(\.id.rawValue) == ["k6", "k5", "k4", "k3", "k2", "k1"] && page.visitIDs.count == 6)
        #expect(page.firstVisitAt == Fixture.date(1, 9))
        // Four of them, most often first, in the newest spelling.
        #expect(page.usual == ["Filter Coffee", "Idli", "vada", "Masala dosa"])
        #expect(page.stamps.map(\.kind) == [.firstVisit, .regular])
        #expect(page.stamps.map(\.visitID.rawValue) == ["k1", "k5"])

        #expect(try await store.stampsEarned(by: .init("k6")).isEmpty)
        #expect(try await store.stampsEarned(by: .init("elsewhere")).map(\.kind) == [.firstVisit])
        _ = try await store.deleteVisit(.init("k2"), now: Fixture.now)
        #expect(try await store.stampsEarned(by: .init("k6")).map(\.kind) == [.regular], "Five again, counting this one")
        #expect(try await store.placePage(Spots.kiosk.id)?.stamps.map(\.visitID.rawValue) == ["k1", "k6"])

        let empty = try #require(try await store.placePage(Spots.brewery.id))
        #expect(empty.visits.isEmpty && empty.firstVisitAt == nil && empty.usual.isEmpty && empty.stamps.isEmpty)
        #expect(try await store.placePage(.init("nowhere")) == nil)
    }

    // MARK: - Journal

    @Test("The journal lists a month by day, newest first, with visits whose place isn't known yet")
    func journal() async throws {
        let store = try await JournalStore.fixture()
        try await visit(store, "morning", at: Spots.kiosk, on: Fixture.date(15, 9))
        try await visit(store, "lunch", at: Spots.tiffin, on: Fixture.date(15, 13))
        try await visit(store, "unplaced", at: nil, on: Fixture.date(12, 20))
        try await visit(store, "first", at: Spots.garage, on: Fixture.date(1, 0, 0))
        try await visit(store, "november", at: Spots.kiosk, on: Fixture.date(30, 23, 59, month: 11))
        try await visit(store, "january", at: Spots.kiosk, on: Fixture.date(1, 0, 0, month: 13))

        let december = try await store.journal(monthContaining: Fixture.now, calendar: calendar)
        #expect(december.map(\.date) == [Fixture.date(15, 0), Fixture.date(12, 0), Fixture.date(1, 0)])
        #expect(december.map { $0.rows.map(\.id.rawValue) } == [["lunch", "morning"], ["unplaced"], ["first"]])
        #expect(december[0].rows.map(\.place?.name) == ["Mango Tree Tiffin Room", "Kaapi Kiosk"])
        #expect(december[1].rows[0].place == nil)
        #expect(try await store.journal(monthContaining: Fixture.date(10, month: 11), calendar: calendar).flatMap(\.rows).map(\.id.rawValue) == ["november"])
        #expect(try await store.journal(in: DateInterval(start: Fixture.date(15, 9), end: Fixture.date(15, 13)), calendar: calendar).flatMap(\.rows).map(\.id.rawValue) == ["morning"])

        // The cat sits on the place visited last, never on a photo without a place.
        #expect(try await store.lastVisit()?.visit.id.rawValue == "january")
        let last = try #require(try await store.lastVisit(asOf: Fixture.date(16)))
        #expect(last.place == Spots.tiffin && last.visit.id.rawValue == "lunch")
        #expect(try await store.lastVisit(asOf: Fixture.date(1, month: 11)) == nil)
    }

    // MARK: - Looking back

    @Test("A week and a month are summed up in places and visits, and hold no figure in rupees")
    func summaries() async throws {
        let store = try await JournalStore.fixture()
        // Before the month: the kiosk is not new in December.
        try await visit(store, "old", at: Spots.kiosk, on: Fixture.date(20, month: 11))
        try await visit(store, "d2", at: Spots.kiosk, on: Fixture.date(2, 9))
        try await visit(store, "d5", at: Spots.brewery, on: Fixture.date(5, 21))
        // The week of the 14th.
        try await visit(store, "d14", at: Spots.kiosk, on: Fixture.date(14, 9))
        try await visit(store, "d15", at: Spots.tiffin, on: Fixture.date(15, 13))
        try await visit(store, "d16", at: Spots.tiffin, on: Fixture.date(16, 13))
        try await visit(store, "d17", at: nil, on: Fixture.date(17, 20))
        try await visit(store, "d20", at: Spots.garage, on: Fixture.date(20, 23))
        try await visit(store, "d21", at: Spots.kiosk, on: Fixture.date(21, 0, 0))
        let deleted = try await visit(store, "gone", at: Spots.brewery, on: Fixture.date(16, 22))
        _ = try await store.deleteVisit(deleted.id, now: Fixture.now)

        let week = try await store.weekSummary(containing: Fixture.now, calendar: calendar)
        #expect(week.interval == Fixture.week)
        #expect(week.placeCount == 3 && week.newPlaceCount == 2)
        #expect(week.visitIDs.map(\.rawValue) == ["d20", "d17", "d16", "d15", "d14"])

        let recap = try await store.recap(monthContaining: Fixture.now, calendar: calendar)
        #expect(recap.interval == calendar.dateInterval(of: .month, for: Fixture.now))
        #expect(recap.visitCount == 8 && recap.placeCount == 4 && recap.newPlaceCount == 3)
        #expect(recap.topPlaces.map(\.place.id) == [Spots.kiosk.id, Spots.tiffin.id, Spots.garage.id])
        #expect(recap.topPlaces.map(\.visitCount) == [3, 2, 1])
        #expect(recap.neighbourhoodCount == 3)
        #expect(recap.visitIDs.count == 8 && !recap.visitIDs.contains(deleted.id))

        let empty = try await store.recap(monthContaining: Fixture.date(10, month: 6), calendar: calendar)
        #expect(empty.visitCount == 0 && empty.placeCount == 0 && empty.topPlaces.isEmpty && empty.visitIDs.isEmpty && empty.neighbourhoodCount == 0)
        let mirror = Mirror(reflecting: recap).children.compactMap(\.label) + Mirror(reflecting: week).children.compactMap(\.label)
        #expect(mirror.count == 11 && AmountWords.found(in: mirror).isEmpty)
    }

    // MARK: - Files

    @Test("A journal survives being closed, refuses a file of the other kind, and can be erased")
    func files() async throws {
        let folder = URL.temporaryDirectory.appending(path: "daijin-journal-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "journal.sqlite")
        do {
            let store = try JournalStore(url: url, kind: .personal, now: Fixture.now)
            try await store.upsertPlace(Spots.kiosk)
            try await visit(store, "v1", photo: "v1")
            try await store.rememberShop("kaapi kiosk", at: Spots.kiosk.id, now: Fixture.now)
            try store.writer.close()
        }
        #expect(throws: JournalError.wrongJournalKind) { try JournalStore(url: url, kind: .demo) }

        let store = try JournalStore(url: url, kind: .personal)
        #expect(store.kind == .personal)
        #expect(try await store.visits().map(\.moment?.fileName) == ["v1.heic"])
        #expect(try await store.rememberedShops() == ["kaapi kiosk": Spots.kiosk.id])

        try await store.eraseAllRecords()
        #expect(try await store.contents().isEmpty)
        try await store.upsertPlace(Spots.kiosk)
        #expect(try await store.places().count == 1, "And it works afterwards")
    }
}
