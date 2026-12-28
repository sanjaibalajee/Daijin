import Foundation
import Testing
@testable import DaijinCore

@Suite("A read under way while friends change")
struct SocialRaceTests {
    private let t = Fixture.now

    /// My phone on a line that can be held, a friend with a visit, and someone who asked.
    private func scene() async throws -> (server: ScriptedSocial, backend: HeldBackend, me: SocialSync, store: SocialStore, asha: Handset, bala: Handset) {
        let server = ScriptedSocial(now: t, cast: .none)
        let asha = try await Handset.joined("asha", on: server), bala = try await Handset.joined("bala", on: server)
        let phone = try await Handset.joined("me", on: server)
        try await server.befriend(phone, asha)
        try await asha.visit(on: Fixture.date(14, 13), note: "Vada")
        try await asha.share()
        await server.passTwoHours()
        try await bala.sync.requestFriend(phone.me, now: t)
        let backend = HeldBackend(phone.backend)
        let store = phone.store
        let sync = SocialSync(store: store, backend: backend, photos: phone.shelf, cache: phone.cache)
        try await sync.pull(now: t)
        #expect(try await store.friends().map(\.id) == [asha.me])
        #expect(try await store.requests().incoming.map(\.id) == [bala.me])
        return (server, backend, sync, store, asha, bala)
    }

    @Test("A request accepted while a read is on its way stays accepted when the older answer lands")
    func accepting() async throws {
        let (_, backend, me, store, asha, bala) = try await scene()
        await backend.holdNext(.changes)
        let reading = Task { try await me.pull(now: t) }
        await backend.untilHeld()

        try await me.acceptFriend(bala.me, now: t)
        // It shows without waiting for the read.
        #expect(try await Set(store.friends().map(\.id)) == [asha.me, bala.me])
        #expect(try await store.requests().incoming.isEmpty)

        await backend.release()
        _ = try await reading.value
        #expect(try await Set(store.friends().map(\.id)) == [asha.me, bala.me])
        #expect(try await store.requests().incoming.isEmpty, "the request came back")
    }

    @Test("Someone blocked or removed while a read is on its way doesn't come back with the older answer", arguments: [true, false])
    func leaving(isBlock: Bool) async throws {
        let (_, backend, me, store, asha, _) = try await scene()
        // Read from the start, so the answer on its way has their visit in it too.
        try await store.writer.write { db in try db.execute(sql: "UPDATE signedIn SET cursorAt = NULL, cursorID = NULL") }
        await backend.holdNext(.changes)
        let reading = Task { try await me.pull(now: t) }
        await backend.untilHeld()

        if isBlock { try await me.block(asha.me, now: t) } else { try await me.removeFriend(asha.me, now: t) }
        await backend.release()
        _ = try await reading.value
        #expect(try await store.friends().isEmpty, "they came back")
        #expect(try await store.feed(calendar: Fixture.calendar).isEmpty)
        #expect(try await store.friendPage(asha.me) == nil)
        // The read went on to its end all the same.
        #expect(try await store.signedIn()?.pulledAt == t)
    }

    @Test("A friend who is accepted late in a read still brings their visits with it")
    func readsOnceMore() async throws {
        let (server, backend, me, store, asha, bala) = try await scene()
        try await bala.visit(on: Fixture.date(13, 13), note: "Idli", photo: "p2")
        try await bala.share()
        await server.passTwoHours()
        // Past the friends already: the last thing a read asks for is held.
        await backend.holdNext(.together)
        let reading = Task { try await me.pull(now: t) }
        await backend.untilHeld()
        try await me.acceptFriend(bala.me, now: t)
        await backend.release()
        _ = try await reading.value
        #expect(try await Set(store.feed(calendar: Fixture.calendar).flatMap(\.items).map(\.author.id)) == [asha.me, bala.me])
    }

    @Test("An answer about plans from before a change of my own doesn't undo it")
    func togetherLate() async throws {
        let (server, backend, me, store, asha, _) = try await scene()
        let plan = PlanDraft(startsAt: t + 2 * 86_400, options: [.init(spot: TogetherPlace(Spots.kiosk))], people: [ScriptedSocial.userID(for: "scripted.me")])
        try await asha.sync.send(.savePlan(plan), now: t)
        try await me.pull(now: t)
        await backend.holdNext(.together)
        let reading = Task { try await me.pull(now: t) }
        await backend.untilHeld()
        #expect(try await me.send(.answerPlan(plan.id, .in, votes: []), now: t) == .sent)
        await backend.release()
        _ = try await reading.value
        #expect(try await store.plan(plan.id, now: t)?.myAnswer == .in)
        #expect(await server.calls.filter { $0 == .answerPlan }.count == 1)
    }
}
