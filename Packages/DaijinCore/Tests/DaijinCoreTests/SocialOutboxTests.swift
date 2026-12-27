import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("What a push says happened, and earlier visits (made-up people only)")
struct SocialOutboxTests {
    private let t = Fixture.now

    private func server(_ limits: ScriptedSocial.Limits = .standard) -> ScriptedSocial {
        ScriptedSocial(now: Fixture.now, cast: .none, limits: limits)
    }

    // MARK: - Who goes first

    @Test("What takes a visit back goes before everything that waits")
    func removalsFirst() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let coffee = try await me.visit(photo: "p1")
        try await me.share()
        for number in 2...5 { try await me.visit(on: Fixture.date(14, 8 + number), note: "Dosa \(number)", photo: "p\(number)") }
        try await me.sync.noteAll(in: me.journal, now: t)
        try await me.journal.setAudience(.onlyMe, for: coffee.id, now: t + 1)
        await server.forgetCalls()
        #expect(try await me.share(now: t + 1).confirmed == 5)
        #expect(await Array(server.calls.prefix(2)) == [.push(SocialPaths.remoteID(for: coffee.id)), .removePhotos])
        #expect(await server.rows(of: me.me).count == 4)
        #expect(await server.storedPaths().count == 8)
    }

    @Test("A price written into a visit's line stays on the iPhone")
    func pricesStay() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        try await me.visit(note: "Filter coffee, ₹40", photo: "p1")
        try await me.visit(on: Fixture.date(14, 9), note: "Rs. 1,250", photo: "p2")
        #expect(try await me.share().confirmed == 2)
        #expect(await Set(server.rows(of: me.me).map { $0.note ?? "" }) == ["Filter coffee", ""])
    }

    @Test("A read that got through ends the wait after a failure")
    func readEndsTheWait() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        try await me.visit()
        await server.setOffline(true)
        #expect(try await me.share().isOffline)
        await server.setOffline(false)
        let resting = try await me.sync.push(now: t + 5)
        #expect(resting.isResting && !resting.isOffline && resting.waiting == 1)
        try await me.sync.pull(now: t + 6)
        #expect(try await me.sync.push(now: t + 6) == SocialSync.PushOutcome(confirmed: 1))
    }

    @Test("Past a day's limit a paw waits and still shows")
    func manyPaws() async throws {
        var limits = ScriptedSocial.Limits()
        limits.reactionsPerDay = 1
        let server = server(limits)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await asha.visit(note: "Idli", photo: "p1")
        try await asha.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p2")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let items = try await me.store.feed(calendar: Fixture.calendar).flatMap(\.items)
        for item in items { try await me.sync.setPaw(true, on: item.id, now: t) }
        #expect(try await me.sync.push(now: t) == SocialSync.PushOutcome(confirmed: 1, refused: 1, waiting: 1))
        #expect(try await me.store.feed(calendar: Fixture.calendar).flatMap(\.items).allSatisfy(\.isPawedByMe))
        await server.advance(by: 86_400)
        #expect(try await me.sync.push(now: t + 86_400) == SocialSync.PushOutcome(confirmed: 1))
    }

    // MARK: - Earlier visits

    @Test("Another word in an earlier visit's note is not the user's word that friends may see it")
    func editIsNoConsent() async throws {
        let server = server()
        let me = try await Handset.make("me", on: server)
        // Chosen by hand long before anyone signed in.
        let old = try await me.visit(on: Fixture.date(14, 13), audience: .friends)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: "Me", adultConfirmedAt: t, consentAt: t))

        try await me.journal.setNote("Filter coffee, two", for: old.id, now: t + 60)
        #expect(try await me.sync.note(old.id, in: me.journal, now: t + 60) == .notShared)
        #expect(try await me.share(now: t + 60) == SocialSync.PushOutcome())
        #expect(await server.rows(of: me.me).isEmpty)

        try await me.journal.setAudience(.friends, for: old.id, now: t + 120)
        #expect(try await me.share(now: t + 120).confirmed == 1)
    }

    @Test("Earlier visits that stayed private are listed, and shared in one step when the user says so")
    func earlierVisits() async throws {
        let server = server()
        let me = try await Handset.make("me", on: server)
        let first = try await me.visit(on: Fixture.date(12, 13), note: "Idli", photo: "p1")
        let second = try await me.visit(on: Fixture.date(14, 13), note: "Vada", photo: "p2")
        let third = try await me.visit(on: Fixture.date(15, 13), note: "Dosa", photo: "p3")
        // Not one friends would see: a brewery, one for the user alone, one without a photo.
        try await me.visit(at: Spots.brewery, on: Fixture.date(13, 20), note: "Stout", photo: "p4")
        try await me.visit(on: Fixture.date(13, 13), photo: "p5", audience: .onlyMe)
        try await me.visit(on: Fixture.date(13, 14), photo: nil)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: "Me", adultConfirmedAt: t, consentAt: t))
        #expect(try await me.share() == SocialSync.PushOutcome())
        #expect(try await me.sync.earlierVisits(in: me.journal, now: t).map(\.id) == [third.id, second.id, first.id])

        // One by hand is no longer among them, whether or not it has gone up.
        try await me.journal.setAudience(.friends, for: second.id, now: t + 60)
        try await me.sync.note(second.id, in: me.journal, now: t + 60)
        #expect(try await me.sync.earlierVisits(in: me.journal, now: t + 60).map(\.id) == [third.id, first.id])

        #expect(try await me.sync.shareEarlierVisits(in: me.journal, now: t + 60) == 2)
        #expect(try await me.sync.push(now: t + 60).confirmed == 3)
        #expect(await Set(server.rows(of: me.me).compactMap(\.note)) == ["Idli", "Vada", "Dosa"])
        #expect(try await me.sync.earlierVisits(in: me.journal, now: t + 60).isEmpty)
        #expect(try await me.store.myProfile()?.sharingSince == nil)
    }

    // MARK: - What the screens read

    @Test("Before the first read an empty list of friends says nothing, and the profile says so")
    func hasRead() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        #expect(try await me.store.myProfile()?.hasRead == false)
        try await me.sync.pull(now: t)
        #expect(try await me.store.myProfile()?.hasRead == true)
        try await me.sync.signOut(now: t)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        #expect(try await me.store.myProfile()?.hasRead == false)
    }

    @Test("All visits' statuses at once are what each says by itself")
    func statuses() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let shared = try await me.visit(photo: "p1")
        let removing = try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        let rude = try await me.visit(on: Fixture.date(16, 15), note: "what a moron", photo: "p3")
        try await me.share()
        let waiting = try await me.visit(on: Fixture.date(16, 16), note: "Vada", photo: "p4")
        let own = try await me.visit(on: Fixture.date(16, 17), photo: "p5", audience: .onlyMe)
        try await me.journal.setAudience(.onlyMe, for: removing.id, now: t)
        try await me.sync.noteAll(in: me.journal, now: t)
        #expect(try await me.store.shareStatuses() == [shared.id: .shared, removing.id: .removing, rude.id: .refused, waiting.id: .waiting])
        for visit in [shared, removing, rude, waiting, own] {
            #expect(try await me.store.shareStatus(of: visit.id) == me.store.shareStatuses()[visit.id] ?? .notShared)
        }
    }

    @Test("The badge worked out from the activity on screen is the badge")
    func badge() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let own = try await me.visit()
        try await asha.visit(note: "Idli", photo: "p2")
        try await me.share()
        try await asha.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: SocialPaths.remoteID(for: own.id), now: t)
        try await asha.sync.push(now: t)
        try await me.sync.pull(now: t)
        let badge = try await me.store.badge()
        #expect(badge.newVisitCount == 1 && badge.newActivityCount == 2)
        #expect(try await me.store.badge(activity: me.store.activity()) == badge)
    }

    @Test("A social file from before keeps what waits in it")
    func migration() throws {
        let queue = try DatabaseQueue()
        try SocialSchema.migrator.migrate(queue, upTo: "safety.social")
        let change = TogetherChange.removeNote(.init("0f0f0f0f-0000-4000-8000-0000000000a1"))
        let text = String(decoding: try JSONEncoder().encode(change), as: UTF8.self)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO togetherOutbox (change, queuedAt) VALUES (?, '2026-12-16 10:00:00.000')", arguments: [text])
        }
        try SocialSchema.migrator.migrate(queue)
        let rows = try queue.read { db in try TogetherRow.fetchAll(db) }
        #expect(rows.map(\.change) == [change] && rows[0].refusedAt == nil)
        #expect(try queue.read { db in try OwedChange.fetchCount(db) } == 0)
    }
}
