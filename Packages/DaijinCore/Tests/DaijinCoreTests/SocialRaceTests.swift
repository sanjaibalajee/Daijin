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

    @Test("A visit shared a moment before everything is read again isn't taken for one deleted elsewhere")
    func sharedJustBefore() async throws {
        // The real server leaves out what is younger than two seconds.
        let server = ScriptedSocial(now: t, cast: .none, settle: 2)
        let phone = try await Handset.joined("me", on: server)
        let backend = HeldBackend(phone.backend)
        let sync = SocialSync(store: phone.store, backend: backend, photos: phone.shelf, cache: phone.cache)
        let visit = try await phone.visit()
        try await phone.share()
        await server.advance(by: 3)
        try await sync.pull(now: t)
        #expect(try await phone.store.contents().visits.count == 1)

        // Away for a month, then a word is changed, and the read starts in the same second.
        await server.advance(by: 31 * 86_400)
        let later = t + 31 * 86_400
        try await phone.journal.setNote("Filter coffee, two", for: visit.id, now: later)
        try await phone.share(now: later)
        await backend.holdNext(.changes)
        let reading = Task { try await sync.pull(now: later) }
        await backend.untilHeld()
        await server.advance(by: 3)
        await backend.release()
        #expect(try await reading.value.withdrawn.isEmpty)
        #expect(try await phone.store.shareStatus(of: visit.id) == .shared)
        #expect(try await phone.store.contents().visits.map(\.note) == ["Filter coffee, two"])
    }

    // MARK: - A send under way

    /// My phone alone, on a line that can be held.
    private func sender() async throws -> (server: ScriptedSocial, backend: HeldBackend, phone: Handset, sync: SocialSync) {
        let server = ScriptedSocial(now: t, cast: .none)
        let phone = try await Handset.joined("me", on: server)
        let backend = HeldBackend(phone.backend)
        return (server, backend, phone, SocialSync(store: phone.store, backend: backend, photos: phone.shelf, cache: phone.cache))
    }

    @Test("A visit taken back while its photo goes up never reaches friends, and its files go in the same run")
    func takenBackMidPush() async throws {
        let (server, backend, phone, sync) = try await sender()
        let visit = try await phone.visit()
        try await sync.noteAll(in: phone.journal, now: t)
        await backend.holdNext(.upload)
        let sending = Task { try await sync.push(now: t) }
        await backend.untilHeld()

        try await phone.journal.setAudience(.onlyMe, for: visit.id, now: t)
        #expect(try await sync.note(visit.id, in: phone.journal, now: t) == .removalQueued)
        await backend.release()
        #expect(try await sending.value == SocialSync.PushOutcome(confirmed: 1))
        // The server never had the row, so there is none it could call deleted.
        #expect(await server.rows(of: phone.me).isEmpty)
        #expect(await server.deletedVisitIDs().isEmpty)
        #expect(await server.storedPaths().isEmpty)
        #expect(try await phone.store.shareStatus(of: visit.id) == .notShared)
    }

    @Test("Signing out while a photo goes up waits for it, and a visit taken back just before is gone for friends")
    func signingOutMidPush() async throws {
        let (server, backend, phone, sync) = try await sender()
        let shared = try await phone.visit()
        try await sync.noteAll(in: phone.journal, now: t)
        #expect(try await sync.push(now: t).confirmed == 1)
        try await phone.visit(on: Fixture.date(16, 9), note: "Dosa", photo: "p2")
        try await sync.noteAll(in: phone.journal, now: t)
        await backend.holdNext(.upload)
        let sending = Task { try await sync.push(now: t) }
        await backend.untilHeld()

        try await phone.journal.setAudience(.onlyMe, for: shared.id, now: t)
        #expect(try await sync.note(shared.id, in: phone.journal, now: t) == .removalQueued)
        let leaving = Task { try await sync.signOut(now: t, patience: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(200))
        await backend.release()
        try await leaving.value
        _ = try? await sending.value
        #expect(await server.rows(of: phone.me).allSatisfy { $0.id != SocialPaths.remoteID(for: shared.id) })
        #expect(try await phone.store.signedIn() == nil)
    }

    @Test("A word changed while the photo goes up is what is sent, once")
    func changedMidPush() async throws {
        let (server, backend, phone, sync) = try await sender()
        let visit = try await phone.visit()
        try await sync.noteAll(in: phone.journal, now: t)
        await server.forgetCalls()
        await backend.holdNext(.upload)
        let sending = Task { try await sync.push(now: t) }
        await backend.untilHeld()
        try await phone.journal.setNote("Filter coffee, two", for: visit.id, now: t)
        #expect(try await sync.note(visit.id, in: phone.journal, now: t) == .queued)
        await backend.release()
        #expect(try await sending.value == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: phone.me).map(\.note) == ["Filter coffee, two"])
        #expect(await server.calls.count == 3)
    }

    @Test("One photo that takes long doesn't hold up the other visits, and what is taken back meanwhile still goes", .timeLimit(.minutes(5)))
    func slowPhoto() async throws {
        let (server, backend, phone, sync) = try await sender()
        for number in 0..<5 { try await phone.visit(on: Fixture.date(16, 9 + number), note: "Dosa \(number)", photo: "p\(number)") }
        try await sync.noteAll(in: phone.journal, now: t)
        await backend.holdNext(.upload)
        let sending = Task { try await sync.push(now: t) }
        await backend.untilHeld()
        while await server.rows(of: phone.me).count < 4 { await Task.yield() }
        let first = try #require(try await phone.journal.visits().first { $0.note == "Dosa 0" })
        try await phone.journal.setAudience(.onlyMe, for: first.id, now: t)
        try await sync.note(first.id, in: phone.journal, now: t)
        await backend.release()
        #expect(try await sending.value.waiting == 0)
        #expect(await Set(server.rows(of: phone.me).compactMap(\.note)).contains("Dosa 0") == false)
        #expect(await server.rows(of: phone.me).count == 4)
        #expect(await server.storedPaths().count == 8)
    }

    // MARK: - Pictures

    @Test("A picture two screens ask for at once is fetched once")
    func onePictureOnce() async throws {
        let (server, backend, me, store, _, _) = try await scene()
        let path = try #require(try await store.feed(calendar: Fixture.calendar).first?.items.first?.visit.thumbPath)
        await server.forgetCalls()
        await backend.holdNext(.fetch)
        let one = Task { try await me.photo(at: path) }
        await backend.untilHeld()
        let two = Task { try await me.photo(at: path) }
        await backend.release()
        #expect(try await one.value == two.value)
        #expect(await server.calls == [.fetch(path)])
    }

    @Test("The server hears at once of the pictures a screen is about to show, but for those that are here")
    func preparing() async throws {
        let (_, backend, me, store, _, _) = try await scene()
        let visit = try #require(try await store.feed(calendar: Fixture.calendar).first?.items.first?.visit)
        let paths = [try #require(visit.photoPath), try #require(visit.thumbPath)]
        await me.preparePhotos(at: paths + ["sample-chai.jpg"])
        #expect(await backend.prepared == [paths.sorted()])
        // One alone is asked for as it is.
        _ = try await me.photo(at: paths[1])
        await me.preparePhotos(at: paths)
        #expect(await backend.prepared.count == 1)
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
