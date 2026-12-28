import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Friends: who sees a visit, decided on one phone and not yet known on another (made-up people only)")
struct StalePhoneTests {
    private let t = Fixture.now
    private let id = Visit.ID("9F2504E0-4F89-41D3-9A0C-0305E82C3301")

    private struct World {
        let server: ScriptedSocial
        /// Two phones of one person, and a friend who isn't a close one.
        let phone: Handset, tablet: Handset, asha: Handset
    }

    /// The visit is on both phones and with friends.
    private func world(settle: TimeInterval = 0) async throws -> World {
        let server = ScriptedSocial(now: t, cast: .none, settle: settle)
        let phone = try await Handset.joined("phone", as: "me", on: server), tablet = try await Handset.joined("tablet", as: "me", on: server)
        let asha = try await Handset.joined("asha", on: server)
        try await server.befriend(phone, asha)
        try await phone.visit(id)
        try await tablet.visit(id)
        #expect(try await phone.share().confirmed == 1)
        // Visible, and past what the server holds back for its two seconds.
        await server.passTwoHours()
        await server.advance(by: 3)
        try await tablet.sync.refresh(journal: tablet.journal, now: t)
        #expect(try await tablet.store.shareStatus(of: id) == .shared)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee"])
        return World(server: server, phone: phone, tablet: tablet, asha: asha)
    }

    private func onServer(_ all: World) async throws -> SharedVisit? {
        try await all.phone.backend.changes(after: nil, limit: 10).visits.first
    }

    // MARK: - Another line is no choice

    @Test("Taken back on one phone, a line changed on the other before it has read that brings nothing back")
    func takenBackElsewhere() async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)

        try await all.tablet.journal.setNote("Filter coffee, two", for: id, now: t + 20)
        let outcome = try await all.tablet.share(now: t + 20)
        #expect(outcome.changedElsewhere == 1 && outcome.confirmed == 0 && outcome.refused == 0 && outcome.stoppedBy == nil)
        #expect(try await onServer(all) == nil)
        try await all.asha.sync.pull(now: t + 20)
        #expect(try await all.asha.feedNotes().isEmpty)

        // The newer word is taken over, and the line stays.
        #expect(try await all.tablet.sync.takeWithdrawals(in: all.tablet.journal, now: t + 30) == [id])
        let kept = try #require(try await all.tablet.journal.visit(id))
        #expect(kept.audience == .onlyMe && kept.note == "Filter coffee, two")
        #expect(try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 40).push == SocialSync.PushOutcome())
        #expect(try await onServer(all) == nil)

        // The user's own switch on that phone shares it again, with the two hours from the start.
        try await all.tablet.journal.setAudience(.friends, for: id, now: t + 60)
        #expect(try await all.tablet.share(now: t + 60).confirmed == 1)
        let again = try #require(try await onServer(all))
        #expect(again.note == "Filter coffee, two" && again.revision == 3)
        #expect(await again.visibleAt > all.server.now + 7_000)
        #expect(try await all.tablet.store.outboxRow(id)?.serverRevision == 3)
    }

    @Test("Made close friends only on one phone, a line or another photo from the other keeps it that way", arguments: [false, true])
    func narrowedElsewhere(withPhoto: Bool) async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.closeFriends, for: id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)
        try await all.asha.sync.pull(now: t + 10)
        #expect(try await all.asha.feedNotes().isEmpty)

        if withPhoto {
            try await all.tablet.journal.setMoment(Spots.photo("p2", at: Fixture.date(16, 13)), for: id, now: t + 20)
        } else {
            try await all.tablet.journal.setNote("Filter coffee, two", for: id, now: t + 20)
        }
        // Refused as it was, read, and sent again for close friends.
        let outcome = try await all.tablet.share(now: t + 20)
        #expect(outcome.changedElsewhere == 1 && outcome.confirmed == 1 && outcome.refused == 0)
        var there = try #require(try await onServer(all))
        #expect(there.audience == .close && there.note == (withPhoto ? "Filter coffee" : "Filter coffee, two"))
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t + 20)
        #expect(try await all.asha.feedNotes().isEmpty)
        #expect(try await all.tablet.sync.takeWithdrawals(in: all.tablet.journal, now: t + 30) == [id])
        #expect(try await all.tablet.journal.visit(id)?.audience == .closeFriends)
        #expect(try await all.tablet.share(now: t + 40) == SocialSync.PushOutcome())

        // Chosen here, it is for all friends again.
        try await all.tablet.journal.setAudience(.friends, for: id, now: t + 60)
        #expect(try await all.tablet.share(now: t + 60).confirmed == 1)
        there = try #require(try await onServer(all))
        #expect(there.audience == .friends)
        try await all.asha.sync.pull(now: t + 60)
        #expect(try await all.asha.feedNotes() == [there.note ?? ""])
    }

    @Test("Sharing it again on this phone is the user's word, also when it hasn't read that it was taken back")
    func chosenHere() async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        try await all.phone.share(now: t + 10)
        // Off and on again on the tablet, without a run in between.
        try await all.tablet.journal.setAudience(.onlyMe, for: id, now: t + 20)
        try await all.tablet.sync.noteAll(in: all.tablet.journal, now: t + 20)
        try await all.tablet.journal.setAudience(.friends, for: id, now: t + 30)
        let outcome = try await all.tablet.share(now: t + 30)
        #expect(outcome.confirmed == 1 && outcome.changedElsewhere == 0)
        #expect(try await onServer(all)?.audience == .friends)
        // The phone it was taken back on doesn't undo that, and says who sees it.
        try await all.phone.sync.refresh(journal: all.phone.journal, now: t + 40)
        #expect(try await onServer(all)?.audience == .friends)
        #expect(try await all.phone.store.shareState(of: id).confirmed == .friends)
        #expect(try await all.phone.journal.visit(id)?.audience == .friends)
    }

    // MARK: - Shared again elsewhere after it was taken back here

    /// Taken back on the phone, which the server has confirmed, and then
    /// shared again on the tablet with another line.
    private func sharedAgain(as audience: Visit.Audience = .friends, phoneReads: Bool = true) async throws -> World {
        let all = try await world()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)
        #expect(try await all.phone.store.shareStatus(of: id) == .notShared)
        if phoneReads { try await all.phone.sync.refresh(journal: all.phone.journal, now: t + 15) }
        try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 20)
        #expect(try await all.tablet.journal.visit(id)?.audience == .onlyMe)
        try await all.tablet.journal.setNote("Filter coffee, two", for: id, now: t + 25)
        try await all.tablet.journal.setAudience(audience, for: id, now: t + 30)
        #expect(try await all.tablet.share(now: t + 30).confirmed == 1)
        return all
    }

    @Test("Shared again on another phone, the one it was taken back on follows, and Only me there takes it back again",
          arguments: [Visit.Audience.friends, .closeFriends], [false, true])
    func followsTheNewerChoice(audience: Visit.Audience, phoneReads: Bool) async throws {
        let all = try await sharedAgain(as: audience, phoneReads: phoneReads)
        let path = try #require(try await onServer(all)?.photoPath)
        await all.server.forgetCalls()
        try await all.phone.sync.pull(now: t + 40)
        #expect(try await all.phone.sync.takeWithdrawals(in: all.phone.journal, now: t + 40) == [id])
        #expect(try await all.phone.journal.visit(id)?.audience == audience)
        let state = try await all.phone.store.shareState(of: id)
        #expect(state.status == .shared && state.confirmed == audience && state.pending == nil)
        // Following sends nothing, neither this phone's line nor its photo.
        #expect(try await all.phone.share(now: t + 41) == SocialSync.PushOutcome())
        #expect(await all.server.calls.allSatisfy { $0 == .changes || $0 == .together })
        #expect(try await onServer(all)?.note == "Filter coffee, two")

        // What is changed here from now on goes up, with the photo that is there.
        try await all.phone.journal.setNote("Filter coffee, three", for: id, now: t + 45)
        #expect(try await all.phone.share(now: t + 45).confirmed == 1)
        let there = try #require(try await onServer(all))
        #expect(there.note == "Filter coffee, three" && there.photoPath == path && there.audience == (audience == .friends ? .friends : .close))

        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 50)
        #expect(try await all.phone.share(now: t + 50).confirmed == 1)
        #expect(await all.server.rows(of: all.phone.me).isEmpty)
        #expect(await all.server.storedPaths().isEmpty)
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t + 60)
        #expect(try await all.asha.feedNotes().isEmpty)
    }

    @Test("Only me chosen right after the read, before the journal heard of it, is the newest word")
    func chosenBeforeTheJournalKnew() async throws {
        let all = try await sharedAgain()
        try await all.phone.sync.pull(now: t + 40)
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 45)
        #expect(try await all.phone.share(now: t + 45).confirmed == 1)
        #expect(try await all.phone.journal.visit(id)?.audience == .onlyMe)
        #expect(await all.server.rows(of: all.phone.me).isEmpty)
    }

    @Test("Deleted on this phone before it was shared again elsewhere, it stays with friends")
    func deletedHere() async throws {
        let all = try await world()
        _ = try await all.phone.journal.deleteVisit(id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)
        try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 20)
        try await all.tablet.journal.setAudience(.friends, for: id, now: t + 30)
        #expect(try await all.tablet.share(now: t + 30).confirmed == 1)
        for seconds in [40.0, 50] {
            #expect(try await all.phone.sync.refresh(journal: all.phone.journal, now: t + seconds).push == SocialSync.PushOutcome())
        }
        #expect(try await onServer(all) != nil)
        #expect(try await all.phone.journal.visit(id)?.isDeleted == true)
        // Asked to by name, it is taken back all the same.
        #expect(try await all.phone.sync.withdraw(SocialPaths.remoteID(for: id), now: t + 60) == .removalQueued)
        #expect(try await all.phone.sync.push(now: t + 60).confirmed == 1)
        #expect(try await onServer(all) == nil)
    }

    @Test("Signed out in between, it follows as well, and says so where it is found")
    func sharedAgainWhileSignedOut() async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)
        try await all.phone.sync.signOut(now: t + 11)
        try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 20)
        try await all.tablet.journal.setAudience(.friends, for: id, now: t + 30)
        #expect(try await all.tablet.share(now: t + 30).confirmed == 1)

        try await all.phone.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 40)
        try await all.phone.sync.pull(now: t + 40)
        let noted = try await all.phone.sync.lookThrough(all.phone.journal, now: t + 40)
        #expect(noted.queued == 0 && noted.changed == [id])
        #expect(try await all.phone.journal.visit(id)?.audience == .friends)
        #expect(try await all.phone.sync.push(now: t + 40) == SocialSync.PushOutcome())
        #expect(try await onServer(all)?.audience == .friends)

        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 50)
        #expect(try await all.phone.share(now: t + 50).confirmed == 1)
        #expect(try await onServer(all) == nil)
    }

    @Test("An answer from before this phone took it back doesn't pass for another phone sharing it again")
    func oldAnswer() async throws {
        let all = try await world()
        // Decided once more elsewhere, so the old answer is news to this phone.
        try await all.tablet.journal.setAudience(.closeFriends, for: id, now: t + 5)
        #expect(try await all.tablet.share(now: t + 5).confirmed == 1)
        let backend = HeldBackend(all.phone.backend)
        let sync = SocialSync(store: all.phone.store, backend: backend, photos: all.phone.shelf, cache: all.phone.cache)
        await backend.holdNext(.changes)
        let reading = Task { try await sync.pull(now: t + 10) }
        await backend.untilHeld()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        #expect(try await all.phone.share(now: t + 10).confirmed == 1)
        await backend.release()
        _ = try await reading.value
        #expect(try await sync.takeWithdrawals(in: all.phone.journal, now: t + 20).isEmpty)
        #expect(try await all.phone.journal.visit(id)?.audience == .onlyMe)
        #expect(try await all.phone.store.shareState(of: id) == ShareState.none)
    }

    @Test("What the server holds back for two seconds is waited for: until it was read, the visit isn't sent again")
    func settling() async throws {
        let all = try await world(settle: 2)
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        try await all.phone.share(now: t + 10)
        try await all.tablet.journal.setNote("Filter coffee, two", for: id, now: t + 11)
        #expect(try await all.tablet.share(now: t + 11).changedElsewhere == 1)
        // Not read yet, so nothing is known, and nothing goes round in circles either.
        await all.server.forgetCalls()
        #expect(try await all.tablet.sync.push(now: t + 11, force: true).changedElsewhere == 0)
        #expect(await all.server.calls.isEmpty)
        #expect(try await all.tablet.journal.visit(id)?.audience == .friends)

        await all.server.advance(by: 3)
        try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 14)
        #expect(try await all.tablet.journal.visit(id)?.audience == .onlyMe)
        #expect(await all.server.rows(of: all.phone.me).isEmpty)
    }

    @Test("A phone signed in again, or one with a backup in it, takes over what another phone decided", arguments: [Visit.Audience.onlyMe, .closeFriends], [false, true])
    func signedInAgain(audience: Visit.Audience, isBackup: Bool) async throws {
        let all = try await world()
        if !isBackup { try await all.phone.sync.signOut(now: t) }
        try await all.tablet.journal.setAudience(audience, for: id, now: t + 10)
        #expect(try await all.tablet.share(now: t + 10).confirmed == 1)

        let back: Handset
        if isBackup {
            back = try await Handset.joined("new", as: "me", on: all.server)
            try await back.visit(id)
        } else {
            back = all.phone
            try await back.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 20)
        }
        await all.server.forgetCalls()
        try await back.sync.pull(now: t + 20)
        // Found only while the journal is looked through, and told all the same.
        let noted = try await back.sync.lookThrough(back.journal, now: t + 20)
        #expect(noted.changed == [id])
        try await back.sync.push(now: t + 20)
        #expect(try await back.journal.visit(id)?.audience == audience)
        #expect(await all.server.calls.allSatisfy { $0 == .changes || $0 == .together })
        #expect(await all.server.rows(of: back.me).count == (audience == .onlyMe ? 0 : 1))

        // Said otherwise on this phone since, it is that.
        try await back.journal.setAudience(.friends, for: id, now: t + 60)
        #expect(try await back.share(now: t + 60).confirmed == 1)
        #expect(try await onServer(all)?.audience == .friends)
    }

    // MARK: - After a long time, or without a first read

    @Test("Deleted elsewhere so long ago that the server's housekeeping was there, a phone signed in again doesn't share it")
    func purged() async throws {
        let all = try await world()
        try await all.phone.sync.signOut(now: t)
        _ = try await all.tablet.journal.deleteVisit(id, now: t + 10)
        #expect(try await all.tablet.share(now: t + 10).confirmed == 1)
        await all.server.advance(by: 31 * 86_400)
        #expect(await all.server.purgeExpired() == 1)

        let later = t + 32 * 86_400
        try await all.phone.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: later)
        try await all.phone.sync.refresh(journal: all.phone.journal, now: later)
        #expect(await all.server.rows(of: all.phone.me).isEmpty)
        #expect(try await all.phone.journal.visit(id)?.audience == .onlyMe)
        #expect(try await all.phone.store.shareState(of: id) == ShareState.none)

        // Chosen here since, it is shared, and counts on from where it was.
        try await all.phone.journal.setAudience(.friends, for: id, now: later + 60)
        #expect(try await all.phone.share(now: later + 60).confirmed == 1)
        #expect(try await onServer(all)?.revision == 3)
    }

    @Test("Until the first read after signing in nothing is shared, whatever the last session couldn't send", arguments: [Visit.Audience.onlyMe, .closeFriends])
    func firstReadFails(audience: Visit.Audience) async throws {
        let all = try await world()
        // A line that didn't get through before the session ended.
        await all.server.setOffline(true)
        try await all.phone.journal.setNote("Filter coffee, two", for: id, now: t + 5)
        try await all.phone.share(now: t + 5)
        try await all.phone.sync.signOut(now: t + 6)
        #expect(try await all.phone.store.contents().owed.count == 1)
        await all.server.setOffline(false)
        try await all.tablet.journal.setAudience(audience, for: id, now: t + 10)
        #expect(try await all.tablet.share(now: t + 10).confirmed == 1)
        let before = await all.server.rows(of: all.phone.me)

        try await all.phone.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 20)
        await all.server.fail { call, _ in call == .changes ? .offline : nil }
        await all.server.forgetCalls()
        try await all.phone.sync.refresh(journal: all.phone.journal, now: t + 20)
        #expect(await all.server.rows(of: all.phone.me) == before)
        #expect(await all.server.calls.allSatisfy { $0 == .changes })
        #expect(try await all.phone.store.outbox().isEmpty)

        await all.server.fail(nil)
        try await all.phone.sync.refresh(journal: all.phone.journal, now: t + 4_000, force: true)
        #expect(try await all.phone.journal.visit(id)?.audience == audience)
        #expect(try await all.phone.store.contents().owed.isEmpty)
        let after = await all.server.rows(of: all.phone.me)
        #expect(after.map(\.audience) == (audience == .onlyMe ? [] : [.close]))
        // Put right without taking it away first.
        #expect(after.map(\.note) == (audience == .onlyMe ? [] : ["Filter coffee, two"]))
        try await all.asha.sync.pull(now: t + 4_000)
        #expect(try await all.asha.feedNotes().isEmpty)
    }

    // MARK: - Signing out

    @Test("Made close friends only and not sent yet, that still goes when the user signs out, with the rest left for later", arguments: [false, true])
    func signingOutNarrows(isRefused: Bool) async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.closeFriends, for: id, now: t + 10)
        try await all.phone.journal.setMoment(Spots.photo("p2", at: Fixture.date(16, 13)), for: id, now: t + 10)
        #expect(try await all.phone.sync.noteAll(in: all.phone.journal, now: t + 10) == 1)
        await all.server.forgetCalls()
        // Refused, it is taken back instead.
        if isRefused { await all.server.fail { _, index in index == 0 ? .refused : nil } }
        try await all.phone.sync.signOut(now: t + 10)
        await all.server.fail(nil)
        #expect(await all.server.rows(of: all.phone.me).map(\.audience) == (isRefused ? [] : [.close]))
        try await all.asha.sync.pull(now: t + 20)
        #expect(try await all.asha.feedNotes().isEmpty)
    }

    // MARK: - Two choices

    @Test("Shared again here and not sent, then made close friends only elsewhere: the narrower one stands until the user chooses again")
    func narrowerWins() async throws {
        let all = try await world()
        try await all.phone.journal.setAudience(.onlyMe, for: id, now: t + 10)
        try await all.phone.share(now: t + 10)
        try await all.phone.journal.setAudience(.friends, for: id, now: t + 20)
        #expect(try await all.phone.sync.noteAll(in: all.phone.journal, now: t + 20) == 1)

        try await all.tablet.sync.refresh(journal: all.tablet.journal, now: t + 25)
        try await all.tablet.journal.setAudience(.closeFriends, for: id, now: t + 30)
        #expect(try await all.tablet.share(now: t + 30).confirmed == 1)

        try await all.phone.sync.refresh(journal: all.phone.journal, now: t + 40)
        #expect(try await all.phone.journal.visit(id)?.audience == .closeFriends)
        #expect(try await onServer(all)?.audience == .close)
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t + 40)
        #expect(try await all.asha.feedNotes().isEmpty)

        try await all.phone.journal.setAudience(.friends, for: id, now: t + 50)
        #expect(try await all.phone.share(now: t + 50).confirmed == 1)
        #expect(try await onServer(all)?.audience == .friends)
    }

    // MARK: - Files

    @Test("Pictures that went up for a visit the server didn't take are sent again once it may have swept them")
    func sweptFiles() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        await server.fail { call, _ in
            if case .push = call { return .conflict }
            return nil
        }
        #expect(try await me.share().refused == 1)
        let paths = try await me.paths(of: visit.id)
        #expect(await server.storedPaths() == paths.sorted())
        // Within the day they are counted on.
        await server.forgetCalls()
        try await me.share(now: t + 3_600, force: true)
        #expect(await server.calls == [.push(SocialPaths.remoteID(for: visit.id))])

        try await me.backend.removePhotos(at: paths)
        await server.fail(nil)
        #expect(try await me.share(now: t + 3 * 86_400, force: true).confirmed == 1)
        #expect(await server.storedPaths() == paths.sorted())

        // A visit names them now, so they stay, and another line doesn't send them again.
        try await me.journal.setNote("Filter coffee, two", for: visit.id, now: t + 9 * 86_400)
        await server.forgetCalls()
        #expect(try await me.share(now: t + 9 * 86_400).confirmed == 1)
        #expect(await server.calls == [.push(SocialPaths.remoteID(for: visit.id))])
    }

    // MARK: - What the phone says of it

    @Test("Who sees a visit is what the server last heard, and what the user chose since is on its way")
    func shareState() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        #expect(try await me.store.shareState(of: visit.id) == ShareState.none)

        await server.setOffline(true)
        try await me.share()
        var state = try await me.store.shareState(of: visit.id)
        #expect(state == ShareState(status: .waiting, confirmed: .onlyMe, pending: .friends) && !state.stillSeenByMore)
        await server.setOffline(false)
        try await me.share(force: true)
        #expect(try await me.store.shareState(of: visit.id) == ShareState(status: .shared, confirmed: .friends))
        try await me.sync.pull(now: t)
        let visibleAt = try #require(try await me.store.shareState(of: visit.id).visibleAt)
        #expect(visibleAt > t + 7_000)

        // Fewer people, said while the server is out of reach: friends still see it.
        await server.setOffline(true)
        try await me.journal.setAudience(.closeFriends, for: visit.id, now: t + 1)
        try await me.share(now: t + 1)
        state = try await me.store.shareState(of: visit.id)
        #expect(state.confirmed == .friends && state.pending == .closeFriends && state.stillSeenByMore)
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t + 2)
        try await me.share(now: t + 2)
        state = try await me.store.shareState(of: visit.id)
        #expect(state == ShareState(status: .removing, confirmed: .friends, visibleAt: visibleAt, pending: .onlyMe) && state.stillSeenByMore)
        #expect(try await me.store.shareStates() == [visit.id: state])

        await server.setOffline(false)
        #expect(try await me.share(now: t + 3, force: true).confirmed == 1)
        #expect(try await me.store.shareState(of: visit.id) == ShareState.none)
    }

    @Test("A line too long for the server isn't cut: nothing goes up, the visit says so, and what friends have stays")
    func nothingIsCut() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit(note: "Idli")
        try await me.share()
        // 150 letters to Swift, 300 to Postgres.
        try await me.journal.setNote(String(repeating: "🇮🇳", count: 150), for: visit.id, now: t + 1)
        await server.forgetCalls()
        #expect(try await me.share(now: t + 1).confirmed == 0)
        #expect(await server.calls.isEmpty)
        #expect(try await me.store.shareState(of: visit.id) == ShareState(status: .refused, confirmed: .friends))
        #expect(await server.rows(of: me.me).map(\.note) == ["Idli"])

        let whole = String(repeating: "🇮🇳", count: 140)
        try await me.journal.setNote(whole, for: visit.id, now: t + 2)
        #expect(try await me.share(now: t + 2).confirmed == 1)
        #expect(await server.rows(of: me.me).map(\.note) == [whole])
    }

    // MARK: - Which picture the server has

    @Test("A photo taken again while signed out goes up once the user is back, and nothing else does")
    func retakenWhileSignedOut() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let coffee = try await me.visit(photo: "p1"), idli = try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        try await me.share()
        let before = try await me.paths(of: coffee.id), kept = try await me.paths(of: idli.id)
        try await me.sync.signOut(now: t)
        try await me.journal.setMoment(Spots.photo("p3", at: Fixture.date(16, 13)), for: coffee.id, now: t + 10)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 20)
        #expect(try await me.sync.refresh(journal: me.journal, now: t + 20).push.confirmed == 1)
        let after = try await me.paths(of: coffee.id)
        #expect(Set(after).isDisjoint(with: before))
        #expect(await Set(server.storedPaths()) == Set(after + kept))
        #expect(await server.rows(of: me.me).compactMap(\.photoPath).contains(after[0]))
        let copy = me.shelf.directory.appending(path: "copy.jpg")
        try await me.backend.fetchPhoto(at: after[0], to: copy)
        #expect(try Data(contentsOf: copy) == Data("photo of p3.heic".utf8))
        #expect(try await me.sync.refresh(journal: me.journal, now: t + 30).push == SocialSync.PushOutcome())
    }

    @Test("A picture sent before paths had a mark is taken for the one the phone has, and isn't sent again")
    func withoutAMark() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        // As an earlier version of Daijin named them.
        let remote = SocialPaths.remoteID(for: visit.id), token = SocialPaths.randomToken()
        let upload = VisitUpload(
            id: remote, place: PlaceReference(Spots.kiosk), visitedAt: visit.startedAt, note: visit.note,
            photoPath: SocialPaths.photo(user: me.me, visit: remote, token: token), thumbPath: SocialPaths.thumb(user: me.me, visit: remote, token: token)
        )
        let files = try await me.shelf.uploads(forPhoto: "p1", thumb: "t1")
        try await me.backend.uploadPhoto(from: files.photo, to: upload.photoPath)
        try await me.backend.uploadPhoto(from: files.thumb, to: upload.thumbPath)
        try await me.backend.push(.visit(upload))
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome())
        #expect(try await me.paths(of: visit.id) == [upload.photoPath, upload.thumbPath])
        #expect(try await me.store.shareStatus(of: visit.id) == .shared)
    }

    // MARK: - A file from before

    @Test("A social file from before knows which waiting visits were the user's choice, and reads everything once more")
    func migration() throws {
        let queue = try DatabaseQueue()
        try SocialSchema.migrator.migrate(queue, upTo: "owed.social")
        func upload(_ audience: SharedVisit.Audience) -> VisitUpload {
            var upload = VisitUpload(id: .init("v"), place: PlaceReference(Spots.kiosk), visitedAt: Fixture.date(15, 13), note: "Idli", photoPath: "p", thumbPath: "t")
            upload.audience = audience
            return upload
        }
        func text(_ upload: VisitUpload) throws -> String { String(decoding: try JSONEncoder().encode(upload), as: UTF8.self) }
        // Opened to all friends; another line on a visit friends have; shared again after it was taken back.
        let rows = [("a", upload(.friends), upload(.close)), ("b", upload(.friends), upload(.friends)), ("c", upload(.friends), upload(.friends).tombstone)]
        let values = try rows.map { ($0.0, try text($0.1), try text($0.2)) }
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO signedIn (id, userID, handle, displayName, signedInAt, cursorAt, cursorID)
                VALUES (1, 'u', 'me_test', 'Me', '2026-12-16 10:00:00.000', '1', 'x')
                """)
            for (id, wanted, sent) in values {
                try db.execute(sql: """
                    INSERT INTO outbox (visitID, remoteID, wanted, sent, removal, photoName, thumbName, stalePaths, revision, pendingSince, touchedAt, attempts)
                    VALUES (?, ?, ?, ?, 0, 'p', 't', '[]', 2, '2026-12-16 10:00:00.000', '2026-12-16 09:00:00.000', 0)
                    """, arguments: [id, id, wanted, sent])
            }
        }
        try SocialSchema.migrator.migrate(queue)
        try queue.read { db in
            #expect(try Bool.fetchAll(db, sql: "SELECT again FROM outbox ORDER BY visitID") == [true, false, true])
            #expect(try OutboxRow.fetchAll(db).allSatisfy { $0.revivedAt == nil && $0.isPending })
            let account = try #require(try SignedIn.fetchOne(db))
            #expect(account.userID == .init("u") && account.cursor == nil && account.consentVersion == nil)
        }
    }
}
