import Foundation
import Testing
@testable import DaijinCore

@Suite("Deleted visits that can come back (made-up places only)")
struct RecentlyDeletedTests {
    private static let day: TimeInterval = 86_400

    /// A visit with a photo, deleted now.
    private func deleted() async throws -> JournalStore {
        let store = try await JournalStore.fixture()
        try await store.addVisit(
            id: .init("gone"), at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Vada", origin: .photo, audience: .friends,
            moment: Spots.photo("gone"), with: ["Asha"], now: Fixture.now
        )
        try await store.addVisit(id: .init("kept"), at: Spots.kiosk.id, startedAt: Fixture.date(14, 13), origin: .photo, moment: Spots.photo("kept"), now: Fixture.now)
        _ = try await store.deleteVisit(.init("gone"), now: Fixture.now)
        return store
    }

    @Test("It is listed for thirty days, and a sweep of older ones leaves it its photo")
    func listed() async throws {
        let store = try await deleted()
        let soon = Fixture.now + 29 * Self.day
        #expect(try await store.recentlyDeletedVisits(now: soon).map(\.place?.name) == ["Kaapi Kiosk"])
        #expect(try await store.filesToSweep(discardedBefore: soon - JournalStore.keptAfterDelete).isEmpty)
        #expect(try await store.namedFiles() == ["gone.heic", "gone.thumb.heic", "kept.heic", "kept.thumb.heic"])

        let late = Fixture.now + 31 * Self.day
        #expect(try await store.recentlyDeletedVisits(now: late).isEmpty)
        let names = try await store.filesToSweep(discardedBefore: late - JournalStore.keptAfterDelete)
        #expect(names == ["gone.heic", "gone.thumb.heic"])
        try await store.didSweep(names)
        #expect(try await store.namedFiles() == ["kept.heic", "kept.thumb.heic"])
        await #expect(throws: JournalError.changedSinceUndo) { try await store.restoreDeletedVisit(.init("gone"), now: late) }
    }

    @Test("Brought back it is whole and the user's alone")
    func restored() async throws {
        let store = try await deleted()
        let back = try await store.restoreDeletedVisit(.init("gone"), now: Fixture.now + Self.day)
        #expect(back.note == "Vada" && back.moment?.fileName == "gone.heic" && back.audience == .onlyMe && back.isAudienceChosen && back.audienceChosenAt == nil)
        #expect(try await store.companions(at: back.id).map(\.name) == ["Asha"])
        #expect(try await store.visits().map(\.id.rawValue) == ["gone", "kept"])
        #expect(try await store.recentlyDeletedVisits(now: Fixture.now + Self.day).isEmpty)
        #expect(try await store.filesToSweep(discardedBefore: .distantFuture).isEmpty)
        await #expect(throws: JournalError.visitNotFound) { try await store.restoreDeletedVisit(back.id, now: Fixture.now) }
    }

    @Test("Deleted for good, its files are the caller's to remove and nothing brings it back")
    func forGood() async throws {
        let store = try await deleted()
        // One that wasn't deleted is not touched.
        let names = try await store.deleteForGood([.init("gone"), .init("kept")], now: Fixture.now + 60)
        #expect(names == ["gone.heic", "gone.thumb.heic"])
        #expect(try await store.recentlyDeletedVisits(now: Fixture.now + 60).isEmpty)
        await #expect(throws: JournalError.changedSinceUndo) { try await store.restoreDeletedVisit(.init("gone"), now: Fixture.now + 60) }
        // Stopped before the files were removed, a sweep names them again.
        #expect(try await store.filesToSweep(discardedBefore: Fixture.now + 60) == names)
        try await store.didSweep(names)
        #expect(try await store.visits().map(\.moment?.fileName) == ["kept.heic"])
        #expect(try await store.visit(.init("gone"))?.isDeleted == true, "Known as deleted, so its payment doesn't make it again")
    }
}

@Suite("After a payment: a photo that is there already, and shops that never ask")
struct BeforeAskingTests {
    private let shot = Fixture.date(15, 13)
    private let shop = MerchantIdentity(name: "KAAPI KIOSK").key

    private func store(window: String? = nil) async throws -> JournalStore {
        let store = try await JournalStore.fixture()
        if let window { try await store.openWindow(CaptureWindow(sourceItemID: window, openedAt: shot), now: shot) }
        try await store.addVisit(
            id: .init("shot"), at: Spots.kiosk.id, startedAt: shot, origin: .photo, moment: Spots.photo("shot", at: shot, where: Spots.mylapore),
            window: window, now: shot
        )
        return store
    }

    @Test("A photo from the last three hours is found by where the tap was")
    func byPlace() async throws {
        let store = try await store(), near = Spots.mylapore.moved(east: 100), far = Spots.mylapore.moved(east: 500)
        #expect(try await store.recentPhoto(near: near, shop: nil, before: shot + 3_600)?.id.rawValue == "shot")
        #expect(try await store.recentPhoto(near: near, shop: nil, before: shot + 4 * 3_600) == nil)
        #expect(try await store.recentPhoto(near: far, shop: nil, before: shot + 3_600) == nil)
        #expect(try await store.recentPhoto(near: nil, shop: shop, before: shot + 3_600) == nil)
        // The bank was slower than the camera.
        #expect(try await store.recentPhoto(near: near, shop: nil, before: shot - 60) != nil)
    }

    @Test("And by the shop the user gave a place for, unless it has a payment already")
    func byShop() async throws {
        let store = try await store()
        #expect(try await store.rememberShop(shop, at: Spots.kiosk.id, now: shot))
        #expect(try await store.recentPhoto(near: nil, shop: shop, before: shot + 3_600)?.id.rawValue == "shot")
        let paid = try await self.store(window: "t1")
        #expect(try await paid.recentPhoto(near: Spots.mylapore, shop: nil, before: shot + 3_600) == nil)
    }

    @Test("A shop that never asks is kept by its name, taken back, and never a payment gateway")
    func quiet() async throws {
        let store = try await JournalStore.fixture(), key = MerchantIdentity(name: "Temple Road Chemists").key
        #expect(try await store.isQuiet(key) == false)
        #expect(try await store.neverAsk(at: "TEMPLE ROAD CHEMISTS", now: Fixture.now))
        #expect(try await store.neverAsk(at: "Temple Road Chemists", now: Fixture.now))
        #expect(try await store.isQuiet(key))
        #expect(try await store.quietShops().map(\.name) == ["Temple Road Chemists"])
        #expect(try await store.neverAsk(at: "Razorpay") == false)
        try await store.askAgain(at: key)
        #expect(try await store.quietShops().isEmpty)

        try await store.neverAsk(at: "Temple Road Chemists", now: Fixture.now)
        try await store.eraseAllRecords()
        #expect(try await store.contents().isEmpty)
    }
}
