import Foundation
import Testing
@testable import DaijinCore

@Suite("Friends without a server: the outbox and what comes back (made-up people only)")
struct SocialSyncTests {
    private let t = Fixture.now
    private let calendar = Fixture.calendar

    private func server() -> ScriptedSocial {
        ScriptedSocial(now: Fixture.now, cast: .none)
    }

    /// The visit is on the server once, with its two files, and nothing waits.
    private func expectSharedOnce(_ visit: Visit, by phone: Handset) async throws {
        let row = try #require(try await phone.store.outboxRow(visit.id))
        #expect(!row.isPending && row.sent == row.wanted && row.photoSentAt != nil && row.thumbSentAt != nil && row.stalePaths.isEmpty)
        #expect(await phone.server.rows(of: phone.me).map(\.id) == [row.remoteID])
        #expect(try await phone.store.journalVisits() == [row.remoteID: visit.id])
        #expect(await Set(phone.server.storedPaths()) == [row.wanted.photoPath, row.wanted.thumbPath])
        #expect(try await phone.store.shareStatus(of: visit.id) == .shared)
    }

    private func cached(_ id: SharedVisit.ID, on phone: Handset) async throws -> SharedVisit? {
        try await phone.store.contents().visits.first { $0.id == id }
    }

    // MARK: - Up

    @Test("A visit is queued once and sent once: its two files, then the row")
    func outboxIsIdempotent() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        #expect(try await me.store.shareStatus(of: visit.id) == .notShared)
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .queued)
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .unchanged)
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        #expect(try await me.store.outbox().count == 1)
        #expect(try await me.store.shareStatus(of: visit.id) == .waiting)
        #expect(try await me.store.myProfile()?.waitingCount == 1)

        await server.forgetCalls()
        let outcome = try await me.sync.push(now: t)
        #expect(outcome == SocialSync.PushOutcome(confirmed: 1))
        let row = try #require(try await me.store.outboxRow(visit.id))
        // The two files go together, so either may be first. The row is last.
        let calls = await server.calls
        #expect(Set(calls.prefix(2)) == [.upload(row.wanted.photoPath), .upload(row.wanted.thumbPath)] && calls.dropFirst(2) == [.push(row.remoteID)])
        // Lowercase on the way out, and the paths the server insists on.
        #expect(row.remoteID.rawValue == visit.id.rawValue.lowercased() && row.remoteID.rawValue != visit.id.rawValue)
        #expect(SocialPaths.isPhotoPath(row.wanted.photoPath, user: me.me, visit: row.remoteID, thumb: false))
        #expect(SocialPaths.isPhotoPath(row.wanted.thumbPath, user: me.me, visit: row.remoteID, thumb: true))
        #expect(await server.rows(of: me.me).map(\.note) == ["Filter coffee"])
        try await expectSharedOnce(visit, by: me)

        // Looking and sending again does nothing at all.
        await server.forgetCalls()
        #expect(try await me.share() == SocialSync.PushOutcome())
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .unchanged)
        #expect(await server.calls.isEmpty)
        try await expectSharedOnce(visit, by: me)
    }

    @Test("Cut short at any step and run again, a visit is on the server once and a delete is one delete")
    func crashRepeat() async throws {
        // The call never arrives.
        for cut in 0..<3 {
            let server = server()
            let me = try await Handset.joined("me", on: server)
            let visit = try await me.visit()
            await server.forgetCalls()
            await server.fail { _, index in index == cut ? .offline : nil }
            let stopped = try await me.share()
            #expect(stopped.stoppedBy == .offline && stopped.confirmed == 0 && stopped.waiting == 1)
            await server.fail(nil)
            #expect(try await me.share(force: true).confirmed == 1)
            try await expectSharedOnce(visit, by: me)
        }

        // The call arrives and its answer doesn't, at each step in turn.
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        await server.forgetCalls()
        for _ in 0..<2 {
            await server.loseReplies(next: 1)
            #expect(try await me.share(force: true).stoppedBy == .offline)
        }
        #expect(try await me.share(force: true).confirmed == 1)
        try await expectSharedOnce(visit, by: me)
        // One file's answer was lost, and it was found already there; so was the row's, and it went twice.
        let calls = await server.calls
        #expect(calls.count { if case .upload = $0 { true } else { false } } == 3 && calls.count { if case .push = $0 { true } else { false } } == 2)

        // Taking it back: the tombstone's answer is lost, then removing the files fails.
        let row = try #require(try await me.store.outboxRow(visit.id))
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        await server.loseReplies(next: 1)
        #expect(try await me.share(force: true).stoppedBy == .offline)
        #expect(await server.deletedVisitIDs() == [row.remoteID])
        #expect(try await me.store.shareStatus(of: visit.id) == .removing)
        await server.fail { call, _ in call == .removePhotos ? .offline : nil }
        #expect(try await me.share(force: true).stoppedBy == .offline)
        #expect(await server.storedPaths().count == 2)
        await server.fail(nil)
        #expect(try await me.share(force: true).confirmed == 1)
        #expect(await server.deletedVisitIDs() == [row.remoteID])
        #expect(await server.storedPaths().isEmpty)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(try await me.store.shareStatus(of: visit.id) == .notShared)
        #expect(try await me.store.outboxRow(visit.id)?.stalePaths == [])
        #expect(try await me.share(force: true) == SocialSync.PushOutcome())
    }

    @Test("Offline, the outbox waits longer each time and sends everything once the server is back")
    func offlineThenRecovery() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        try await me.sync.noteAll(in: me.journal, now: t)

        await server.setOffline(true)
        var outcome = try await me.sync.push(now: t)
        #expect(outcome == SocialSync.PushOutcome(waiting: 1, stoppedBy: .offline, retryAt: t + 30))
        await #expect(throws: SocialError.offline) { try await me.sync.pull(now: t) }

        // Before its time nothing is even tried.
        await server.forgetCalls()
        #expect(outcome.isOffline)
        outcome = try await me.sync.push(now: t + 29)
        #expect(outcome == SocialSync.PushOutcome(waiting: 1, stoppedBy: .offline, retryAt: t + 30, isResting: true))
        // It wasn't asked, so that says nothing about the connection now.
        #expect(!outcome.isOffline)
        #expect(await server.calls.isEmpty)
        outcome = try await me.sync.push(now: t + 30)
        #expect(outcome.retryAt == t + 90)
        // Both files were tried, and the row wasn't.
        #expect(await server.calls.count == 2)
        outcome = try await me.sync.push(now: t + 90)
        #expect(outcome.retryAt == t + 210)
        #expect((1...9).map(SocialSync.backoff(afterFailures:)) == [30, 60, 120, 240, 480, 960, 1_920, 3_600, 3_600])
        // The journal is untouched by any of it.
        #expect(try await me.journal.visits().map(\.id) == [visit.id])

        // Back online: still waiting its turn, unless the user asks.
        await server.setOffline(false)
        await server.forgetCalls()
        #expect(try await me.sync.push(now: t + 100).stoppedBy == .offline)
        #expect(await server.calls.isEmpty)
        outcome = try await me.sync.push(now: t + 100, force: true)
        #expect(outcome == SocialSync.PushOutcome(confirmed: 1))
        try await expectSharedOnce(visit, by: me)

        // Counting starts over, and the usual round reports being offline instead of throwing.
        try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        await server.setOffline(true)
        let round = try await me.sync.refresh(journal: me.journal, now: t + 200)
        #expect(round.pull == nil && round.push == SocialSync.PushOutcome(waiting: 1, stoppedBy: .offline, retryAt: t + 230))
        await server.setOffline(false)
        let next = try await me.sync.refresh(journal: me.journal, now: t + 230)
        #expect(next.pull?.visitCount == 1 && next.push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).count == 2)
    }

    @Test("A visit the server won't take isn't sent again until it is changed, and one without its picture waits")
    func refusedVisitsWait() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let rude = try await me.visit(note: "what a moron")
        try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        // Its picture was swept before it could be sent.
        let lost = try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "missing")
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 3)

        var outcome = try await me.sync.push(now: t)
        // Nothing waits for the refused one: only a change can help it.
        #expect(outcome == SocialSync.PushOutcome(confirmed: 1, refused: 2, waiting: 1))
        #expect(await server.rows(of: me.me).map(\.note) == ["Idli"])
        #expect(try await me.store.shareStatus(of: rude.id) == .refused)
        #expect(try await me.store.shareStatus(of: lost.id) == .waiting)
        #expect(try await me.store.outboxRow(lost.id)?.nextAttemptAt == t + 30)

        await server.forgetCalls()
        #expect(try await me.sync.push(now: t + 10) == SocialSync.PushOutcome(waiting: 1))
        #expect(await server.calls.isEmpty)
        outcome = try await me.sync.push(now: t + 31)
        #expect(outcome.refused == 1)
        #expect(try await me.store.outboxRow(lost.id)?.nextAttemptAt == t + 31 + 60)
        // Not even when the user pulls down.
        let refused = try #require(try await me.store.outboxRow(rude.id))
        #expect(try await me.share(now: t + 32, force: true).refused == 1)
        #expect(try await me.store.outboxRow(rude.id) == refused)
        #expect(await server.calls.isEmpty)

        // Changed, it is tried at once, and its photo is not sent a second time.
        try await me.journal.setNote("Filter coffee", for: rude.id, now: t + 40)
        #expect(try await me.sync.note(rude.id, in: me.journal, now: t + 40) == .queued)
        let row = try #require(try await me.store.outboxRow(rude.id))
        await server.forgetCalls()
        #expect(try await me.sync.push(now: t + 41) == SocialSync.PushOutcome(confirmed: 1, waiting: 1))
        #expect(await server.calls == [.push(row.remoteID)])
        #expect(await server.rows(of: me.me).count == 2)
    }

    @Test("\"Only me\" never uploads, and neither does a visit without a place or a kept photo")
    func onlyMeNeverUploads() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        // A brewery is "Only me" until the user says otherwise.
        let beer = try await me.visit(at: Spots.brewery, note: "Stout", photo: "p1")
        let chosen = try await me.visit(on: Fixture.date(16, 14), photo: "p2", audience: .onlyMe)
        let unphotographed = try await me.visit(on: Fixture.date(16, 15), photo: nil)
        let unplaced = try await me.visit(at: nil, on: Fixture.date(16, 16), photo: "p3")
        #expect(beer.audience == .onlyMe && !beer.isAudienceChosen && unplaced.audience == .onlyMe)

        await server.forgetCalls()
        for visit in [beer, chosen, unphotographed, unplaced] {
            #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .notShared)
            #expect(try await me.store.shareStatus(of: visit.id) == .notShared)
        }
        #expect(try await me.share() == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)
        #expect(await server.storedPaths().isEmpty)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(try await me.store.outbox().isEmpty)

        // Switching to "Only me" before anything was sent leaves nothing to take back.
        let coffee = try await me.visit(on: Fixture.date(16, 12), photo: "p4")
        #expect(try await me.sync.note(coffee.id, in: me.journal, now: t) == .queued)
        try await me.journal.setAudience(.onlyMe, for: coffee.id, now: t)
        #expect(try await me.sync.note(coffee.id, in: me.journal, now: t) == .notShared)
        #expect(try await me.share() == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)
        #expect(try await me.store.outbox().isEmpty)

        // The user's own choice is what shares a brewery, and naming the place shares that photo.
        try await me.journal.setAudience(.friends, for: beer.id, now: t)
        try await me.journal.setPlace(Spots.tiffin.id, for: unplaced.id, now: t)
        #expect(try await me.share().confirmed == 2)
        #expect(await Set(server.rows(of: me.me).compactMap(\.note)) == ["Stout", "Filter coffee"])
    }

    @Test("Editing the note sends the row again; \"Only me\" and deleting send a tombstone")
    func editsAndTombstones() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let visit = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee"])
        let row = try #require(try await me.store.outboxRow(visit.id))

        // The note: one call, and no photo.
        try await me.journal.setNote("Filter coffee, vada", for: visit.id, now: t)
        await server.forgetCalls()
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .queued)
        #expect(try await me.sync.push(now: t).confirmed == 1)
        #expect(await server.calls == [.push(row.remoteID)])
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee, vada"])

        // "Only me" on a shared visit takes it back: the row, then its files.
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        await server.forgetCalls()
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .removalQueued)
        #expect(try await me.store.shareStatus(of: visit.id) == .removing)
        #expect(try await me.sync.push(now: t).confirmed == 1)
        #expect(await server.calls == [.push(row.remoteID), .removePhotos])
        #expect(await server.deletedVisitIDs() == [row.remoteID])
        #expect(await server.storedPaths().isEmpty)
        #expect(try await me.store.shareStatus(of: visit.id) == .notShared)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
        await server.forgetCalls()
        #expect(try await me.share() == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)

        // Back to friends: the same visit, its photo under new names, and the server's two hours over again.
        try await me.journal.setAudience(.friends, for: visit.id, now: t)
        #expect(try await me.share().confirmed == 1)
        let again = try #require(try await me.store.outboxRow(visit.id))
        #expect(again.remoteID == row.remoteID && again.wanted.photoPath != row.wanted.photoPath)
        try await expectSharedOnce(visit, by: me)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee, vada"])

        // Deleting sends a tombstone. Undoing brings the visit back, and this
        // phone's own tombstone coming back in a read doesn't undo the undo.
        let undo = try await me.journal.deleteVisit(visit.id, now: t)
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .removalQueued)
        try await me.sync.push(now: t)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
        try await me.journal.undo(undo, now: t)
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .queued)
        let pulled = try await me.sync.pull(now: t)
        #expect(pulled.tombstoneCount == 1 && pulled.withdrawn.isEmpty)
        #expect(try await me.store.shareStatus(of: visit.id) == .waiting)
        #expect(try await me.sync.push(now: t).confirmed == 1)
        try await expectSharedOnce(visit, by: me)
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee, vada"])

        // A journal that was erased takes its shared visits back too.
        try await me.journal.eraseAllRecords()
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 1)
        try await me.sync.push(now: t)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
    }

    // MARK: - Down

    @Test("A friend's visit appears two hours after the server first had it and its photo, whatever time the phone gave")
    func twoHourDelay() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        // Three hours ago, her phone says. The server has only the phone's word for that.
        let visit = try await asha.visit(on: t - 10_800, note: "Long ago, I say")
        // Sent at once: the wait is the server's, not the outbox's.
        #expect(try await asha.share().confirmed == 1)
        let thumb = try #require(try await asha.store.outboxRow(visit.id)).wanted.thumbPath

        #expect(try await me.sync.pull(now: t).visitCount == 0)
        await #expect(throws: SocialError.notFound) { try await me.sync.photo(at: thumb) }
        await server.advance(by: 7_199)
        #expect(try await me.sync.pull(now: t + 7_199).visitCount == 0)
        #expect(try await me.feedNotes().isEmpty)
        #expect(try await me.store.badge().newVisitCount == 0)
        await #expect(throws: SocialError.notFound) { try await me.sync.photo(at: thumb) }

        await server.advance(by: 2)
        #expect(try await me.sync.pull(now: t + 7_201).visitCount == 1)
        #expect(try await me.feedNotes() == ["Long ago, I say"])
        var item = try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        #expect(item.author.handle == "asha_test" && item.placeName == "Kaapi Kiosk" && item.visit.visitedAt == visit.startedAt)
        #expect(item.visit.visibleAt >= t + 7_200 && item.visit.visibleAt < t + 7_201)
        let file = try await me.sync.photo(at: thumb)
        #expect(try Data(contentsOf: file) == Data("thumb of p1.thumb.heic".utf8))
        // Fetched once.
        await server.forgetCalls()
        #expect(try await me.sync.photo(at: thumb) == file)
        #expect(await server.calls.isEmpty)

        // Another picture on the same visit waits its own two hours, row and file both.
        try await asha.journal.setMoment(Spots.photo("p9", at: t - 10_800), for: visit.id, now: t)
        #expect(try await asha.share().confirmed == 1)
        let swapped = try #require(try await asha.store.outboxRow(visit.id)).wanted.thumbPath
        #expect(swapped != thumb)
        // Until then the visit is with nobody: the picture friends have is the one she just replaced.
        let retaken = try await me.sync.pull(now: t + 7_201)
        #expect(retaken.visitCount == 0 && retaken.tombstoneCount == 1)
        #expect(try await me.feedNotes().isEmpty)
        #expect(!me.hasCached(thumb))
        await #expect(throws: SocialError.notFound) { try await me.sync.photo(at: swapped) }
        await server.passTwoHours()
        #expect(try await me.sync.pull(now: t + 14_402).visitCount == 1)
        item = try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        #expect(item.visit.thumbPath == swapped && item.visit.visibleAt > t + 14_400)
        #expect(try Data(contentsOf: try await me.sync.photo(at: swapped)) == Data("thumb of p9.thumb.heic".utf8))
        // The picture it replaced is no longer on this phone.
        #expect(!me.hasCached(thumb) && me.hasCached(swapped))

        // Her own phone never puts her own visit in her feed.
        try await asha.sync.pull(now: t + 14_402)
        #expect(try await asha.feedNotes().isEmpty)
    }

    @Test("Pages are taken in order, and a read cut short goes on from where it stopped")
    func paging() async throws {
        let server = server()
        let asha = try await Handset.joined("asha", on: server), me = try await Handset.joined("me", on: server, pageSize: 2)
        try await server.befriend(me, asha)
        var visits: [Visit] = []
        for day in 1...5 {
            visits.append(try await asha.visit(on: Fixture.date(16 - day, 13), note: "Day \(day)", photo: "p\(day)"))
        }
        try await asha.share()
        await server.passTwoHours()

        await server.forgetCalls()
        let outcome = try await me.sync.pull(now: t)
        #expect(outcome.pageCount == 3 && outcome.visitCount == 5 && outcome.tombstoneCount == 0)
        #expect(await server.calls == [.changes, .changes, .changes, .together])
        #expect(try await me.feedNotes() == ["Day 1", "Day 2", "Day 3", "Day 4", "Day 5"])
        #expect(try await me.sync.pull(now: t) == SocialSync.PullOutcome(pageCount: 1))

        // Five more, then an edit and a delete of earlier ones.
        for day in 6...10 {
            try await asha.visit(on: Fixture.date(16 - day, 13), note: "Day \(day)", photo: "p\(day)")
        }
        try await asha.share()
        await server.passTwoHours()
        try await asha.journal.setNote("Day 1, again", for: visits[0].id, now: t)
        _ = try await asha.journal.deleteVisit(visits[1].id, now: t)
        try await asha.share()

        // The second page never arrives. The first one is kept, and so is the place it reached.
        await server.forgetCalls()
        await server.fail { call, index in call == .changes && index == 1 ? .offline : nil }
        await #expect(throws: SocialError.offline) { try await me.sync.pull(now: t) }
        #expect(try await me.feedNotes().count == 7)
        await server.fail(nil)
        let rest = try await me.sync.pull(now: t)
        #expect(rest.visitCount == 4 && rest.tombstoneCount == 1 && rest.pageCount == 3)
        #expect(try await me.feedNotes() == ["Day 1, again", "Day 3", "Day 4", "Day 5", "Day 6", "Day 7", "Day 8", "Day 9", "Day 10"])
        #expect(try await me.sync.pull(now: t).visitCount == 0)
    }

    @Test("A new friendship brings the friend's visible visits; an ended one drops everything of theirs")
    func friendshipStartAndEnd() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await asha.visit(on: Fixture.date(10, 13), note: "Thali", photo: "p1")
        try await asha.visit(at: Spots.tiffin, on: Fixture.date(15, 13), note: "Mini meals", photo: "p2")
        try await asha.share()
        await server.passTwoHours()
        try await asha.visit(on: t - 600, note: "Just now", photo: "p3")
        try await asha.share()
        try await me.sync.pull(now: t)
        #expect(try await me.feedNotes().isEmpty)

        // Asked: each sees the request and nothing else.
        #expect(try await me.sync.requestFriend(asha.me, now: t) == .pending)
        try await asha.sync.pull(now: t)
        #expect(try await me.store.requests().outgoing.map(\.profile.handle) == ["asha_test"])
        #expect(try await me.store.requests().incoming.isEmpty)
        #expect(try await asha.store.requests().incoming.map(\.profile.handle) == ["me_test"])
        #expect(try await asha.store.badge().requestCount == 1)
        #expect(try await me.feedNotes().isEmpty)
        #expect(try await me.store.friends().isEmpty)
        #expect(try await me.store.friendPage(asha.me)?.visits.isEmpty == true)

        // Accepted: what was visible before the friendship arrives now, though it is older than the cursor.
        try await asha.sync.acceptFriend(me.me, now: t)
        #expect(try await me.sync.pull(now: t).visitCount == 2)
        #expect(try await me.feedNotes() == ["Mini meals", "Thali"])
        #expect(try await me.store.friends().map(\.handle) == ["asha_test"])
        #expect(try await asha.store.friends().map(\.handle) == ["me_test"])
        #expect(try await me.store.requests() == FriendRequests(incoming: [], outgoing: []))
        #expect(try await me.store.contents().places.count == 2)

        // Ended by her: gone from her phone at once, and from mine with the next read.
        try await asha.sync.removeFriend(me.me, now: t)
        #expect(try await asha.store.friends().isEmpty)
        #expect(try await asha.store.friendPage(me.me) == nil)
        #expect(try await me.feedNotes().count == 2)
        try await me.sync.pull(now: t)
        let left = try await me.store.contents()
        #expect(left.visits.isEmpty && left.places.isEmpty && left.friendships.isEmpty && left.reactions.isEmpty)
        #expect(left.profiles.map(\.id) == [me.me])
        #expect(try await me.store.friendPage(asha.me) == nil)

        // Friends again: the same visits come back once more.
        try await server.befriend(asha, me)
        #expect(try await me.feedNotes() == ["Mini meals", "Thali"])
    }

    @Test("A block hides each from the other, at once on the phone that blocked")
    func blockHidesBothWays() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await me.visit(note: "Mine")
        try await asha.visit(note: "Hers")
        try await me.share()
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        try await asha.sync.pull(now: t)
        let hers = try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        try await me.sync.setPaw(true, on: hers.id, now: t)
        #expect(try await me.feedNotes() == ["Hers"])
        #expect(try await asha.feedNotes() == ["Mine"])

        // Even if the read that follows fails, nothing of hers is left here.
        await server.fail { call, _ in call == .changes ? .offline : nil }
        try await me.sync.block(asha.me, now: t)
        await server.fail(nil)
        #expect(try await me.feedNotes().isEmpty)
        #expect(try await me.store.friends().isEmpty)
        #expect(try await me.store.friendPage(asha.me) == nil)
        #expect(try await me.store.blocked().map(\.handle) == ["asha_test"])
        #expect(try await me.store.myProfile()?.waitingCount == 0)

        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
        #expect(try await asha.store.friends().isEmpty)
        #expect(try await asha.store.friendPage(me.me) == nil)
        #expect(try await asha.sync.findProfiles(handlePrefix: "me_test").isEmpty)
        #expect(try await me.sync.findProfiles(handlePrefix: "asha").isEmpty)
        await #expect(throws: SocialError.notFound) { try await asha.sync.requestFriend(me.me, now: t) }
        #expect(try await asha.sync.refreshBlocked().isEmpty)

        try await me.sync.unblock(asha.me, now: t)
        #expect(try await me.store.blocked().isEmpty)
        #expect(try await asha.sync.findProfiles(handlePrefix: "me_test").map(\.id) == [me.me])
        #expect(try await asha.sync.pull(now: t).visitCount == 0)
        #expect(try await asha.feedNotes().isEmpty)
    }

    @Test("A local change that isn't sent yet beats the server's copy, a delete beats an edit, and paws are a set")
    func pullRules() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let visit = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let mine = SocialPaths.remoteID(for: visit.id)
        #expect(try await cached(mine, on: me)?.note == "Filter coffee")

        // Edited here, not yet sent; meanwhile the server's copy moves because a friend gave it a paw.
        try await me.journal.setNote("Second thoughts", for: visit.id, now: t)
        try await me.sync.note(visit.id, in: me.journal, now: t)
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: mine, now: t)
        try await asha.sync.push(now: t)
        #expect(try await me.sync.pull(now: t).visitCount == 1)
        #expect(try await cached(mine, on: me)?.note == "Second thoughts")
        #expect(try await me.store.paws(on: visit.id).map(\.handle) == ["asha_test"])
        #expect(await server.rows(of: me.me).map(\.note) == ["Filter coffee"])

        // Deleted here, not yet sent: the server's copy doesn't come back.
        _ = try await me.journal.deleteVisit(visit.id, now: t)
        #expect(try await me.sync.note(visit.id, in: me.journal, now: t) == .removalQueued)
        try await asha.sync.setPaw(false, on: mine, now: t)
        try await asha.sync.push(now: t)
        #expect(try await me.sync.pull(now: t).visitCount == 1)
        #expect(try await cached(mine, on: me) == nil)
        try await me.sync.push(now: t)

        // A paw shows at once, twice is once, and a read from before it was sent doesn't take it away.
        let hers = try await asha.visit(note: "Thali", photo: "a1")
        try await asha.share()
        await server.passTwoHours()
        let theirs = SocialPaths.remoteID(for: hers.id)
        try await me.sync.pull(now: t)
        try await me.sync.setPaw(true, on: theirs, now: t)
        try await me.sync.setPaw(true, on: theirs, now: t)
        func item() async throws -> FeedItem {
            try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        }
        #expect(try await item().pawCount == 1)
        #expect(try await item().isPawedByMe)
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: theirs, now: t)
        try await asha.sync.push(now: t)
        try await me.sync.pull(now: t)
        #expect(try await Set(item().visit.reactions.map(\.userID)) == [me.me, asha.me])
        #expect(try await item().isPawedByMe)
        #expect(try await me.sync.push(now: t).confirmed == 1)
        #expect(try await me.store.myProfile()?.waitingCount == 0)
        try await me.sync.pull(now: t)
        #expect(try await item().pawCount == 2)
        try await asha.sync.pull(now: t)
        #expect(try await asha.store.paws(on: hers.id).map(\.handle).sorted() == ["asha_test", "me_test"])

        // Taken back; and a paw for a visit that has gone is quietly dropped.
        try await me.sync.setPaw(false, on: theirs, now: t)
        #expect(try await item().pawCount == 1)
        #expect(try await !item().isPawedByMe)
        try await me.sync.push(now: t)
        _ = try await asha.journal.deleteVisit(hers.id, now: t)
        try await asha.share()
        try await me.sync.setPaw(true, on: theirs, now: t)
        #expect(try await me.sync.push(now: t) == SocialSync.PushOutcome(refused: 1, refusedReactions: [ReactionChange(visitID: theirs)]))
        #expect(try await item().pawCount == 1)
        #expect(try await !item().isPawedByMe)
        try await me.sync.pull(now: t)
        #expect(try await me.feedNotes().isEmpty)
        await #expect(throws: SocialError.notFound) { try await me.sync.setPaw(true, on: theirs, now: t) }
    }

    @Test("Two phones on one account end up holding the same, and a delete on one beats an edit on the other")
    func twoPhonesConverge() async throws {
        let server = server()
        let phone = try await Handset.joined("phone", as: "me", on: server), tablet = try await Handset.joined("tablet", as: "me", on: server)
        let asha = try await Handset.joined("asha", on: server)
        try await server.befriend(phone, asha)
        #expect(phone.me == tablet.me && tablet.me != asha.me)

        // The same journal, restored on both.
        let id = Visit.ID.make()
        try await phone.visit(id)
        try await tablet.visit(id)
        let hers = try await asha.visit(note: "Thali", photo: "a1")
        try await asha.share()
        try await phone.share()
        await server.passTwoHours()
        let mine = SocialPaths.remoteID(for: id), theirs = SocialPaths.remoteID(for: hers.id)

        // The tablet finds its visit already there and sends nothing.
        try await tablet.sync.pull(now: t)
        await server.forgetCalls()
        #expect(try await tablet.sync.noteAll(in: tablet.journal, now: t) == 0)
        #expect(try await tablet.store.shareStatus(of: id) == .shared)
        #expect(try await tablet.share() == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)

        // Paws from a friend and from one of the two phones.
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: mine, now: t)
        try await asha.sync.push(now: t)
        try await phone.sync.pull(now: t)
        try await phone.sync.setPaw(true, on: theirs, now: t)
        try await phone.sync.push(now: t)
        for device in [phone, tablet, asha] { try await device.sync.pull(now: t) }

        let onPhone = try await phone.store.contents(), onTablet = try await tablet.store.contents()
        #expect(onPhone.profiles == onTablet.profiles && onPhone.friendships == onTablet.friendships && onPhone.places == onTablet.places)
        #expect(onPhone.visits == onTablet.visits && onPhone.reactions == onTablet.reactions)
        #expect(onPhone.visits.count == 2 && onPhone.reactions.count == 2 && onPhone.paws.isEmpty && onTablet.paws.isEmpty)
        let feed = try await phone.store.feed(calendar: calendar)
        #expect(try await tablet.store.feed(calendar: calendar) == feed)
        #expect(feed.first?.items.map(\.isPawedByMe) == [true] && feed.first?.items.first?.pawCount == 1)
        #expect(try await tablet.store.paws(on: id).map(\.handle) == ["asha_test"])
        #expect(try await phone.store.paws(on: id).map(\.handle) == ["asha_test"])

        // The tablet edits while the phone deletes. The delete wins, and stays won.
        try await tablet.journal.setNote("Changed on the tablet", for: id, now: t)
        #expect(try await tablet.sync.note(id, in: tablet.journal, now: t) == .queued)
        _ = try await phone.journal.deleteVisit(id, now: t)
        try await phone.share()
        #expect(try await tablet.sync.pull(now: t).withdrawn == [id])
        #expect(try await tablet.store.shareStatus(of: id) == .notShared)
        await server.forgetCalls()
        #expect(try await tablet.share() == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)
        #expect(await server.rows(of: phone.me).isEmpty)
        try await asha.sync.pull(now: t)
        #expect(try await asha.store.contents().visits.map(\.id) == [theirs])
        // The tablet's journal still has the visit: only the sharing ended.
        #expect(try await tablet.journal.visit(id)?.note == "Changed on the tablet")

        // Until the user shares it again from the tablet.
        try await tablet.journal.setAudience(.friends, for: id, now: t + 60)
        #expect(try await tablet.sync.note(id, in: tablet.journal, now: t + 60) == .queued)
        #expect(try await tablet.sync.push(now: t + 60).confirmed == 1)
        #expect(await server.rows(of: tablet.me).map(\.note) == ["Changed on the tablet"])
        #expect(await server.storedPaths().count { $0.hasPrefix(tablet.me.rawValue) } == 2)
        try await phone.sync.pull(now: t + 60)
        #expect(try await cached(mine, on: phone)?.note == "Changed on the tablet")
    }

    // MARK: - Session

    @Test("Earlier visits are queued only if the user said so at sign-in, and nothing at all before there is a profile")
    func signInChoice() async throws {
        let server = server()
        let me = try await Handset.make("me", on: server)
        let old = try await me.visit(on: Fixture.date(14, 13), photo: "p1")
        try await me.visit(on: Fixture.date(13, 13), note: "Idli", photo: "p2")
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        #expect(try await me.sync.push(now: t).stoppedBy == .signedOut)

        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        #expect(try await me.store.session() == SocialSession(userID: me.me))
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: "Me", adultConfirmedAt: t, consentAt: t))
        #expect(try await me.store.session() == SocialSession(userID: me.me, handle: "me_test", displayName: "Me", joinedAt: t))
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        #expect(try await me.store.myProfile()?.sharingSince == t)

        // From now on.
        let new = try await me.visit(on: t + 60, note: "Vada", photo: "p3")
        #expect(try await me.sync.note(new.id, in: me.journal, now: t + 120) == .queued)
        // One earlier visit, picked by hand.
        try await me.journal.setAudience(.friends, for: old.id, now: t + 180)
        #expect(try await me.sync.note(old.id, in: me.journal, now: t + 180) == .queued)
        #expect(try await me.sync.noteAll(in: me.journal, now: t + 180) == 0)
        // The other answer.
        try await me.sync.setSharesEarlierVisits(true, now: t + 180)
        #expect(try await me.sync.noteAll(in: me.journal, now: t + 180) == 1)
        #expect(try await me.store.outbox().count == 3)
        #expect(try await me.store.myProfile()?.sharedVisitCount == 3)

        // At launch: the same session keeps everything, a session that ended leaves nothing.
        #expect(try await me.sync.restore(now: t)?.handle == "me_test")
        #expect(try await me.store.outbox().count == 3)
        try await me.backend.signOut()
        #expect(try await me.sync.restore(now: t) == nil)
        #expect(try await me.store.contents().isEmpty)
        // A session this file knows nothing about starts with earlier visits private.
        _ = try await me.backend.signIn(with: .scripted("me"))
        #expect(try await me.sync.restore(now: t + 300)?.hasProfile == true)
        #expect(try await me.store.myProfile()?.sharingSince == t + 300)
        #expect(try await me.sync.noteAll(in: me.journal, now: t + 300) == 0)
    }

    @Test("Signing out and deleting the account empty the social file and leave the journal and the ledger as they were")
    func signOutAndAccountDeletion() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let ledger = try await LedgerStore.fixture()
        let first = try await me.visit(photo: "p1")
        try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        try await me.visit(at: Spots.brewery, on: Fixture.date(15, 20), note: "Stout", photo: "p3")
        try await ledger.linkVisit(first.id, to: try await ledger.add(paise: 185_00, merchant: "Kaapi Kiosk", at: Fixture.date(16, 13)), now: t)
        try await asha.visit(note: "Thali")
        try await asha.share()
        try await me.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let hers = try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        try await me.sync.setPaw(true, on: hers.id, now: t)
        let before = try await me.store.contents()
        #expect(!before.isEmpty && before.outbox.count == 2 && before.paws.count == 1 && before.visits.count == 3)
        let journal = try await me.journal.contents()
        let links = try await ledger.visitLinks().count, spent = try await ledger.entryCount()

        // Signing out works without the server, and deletes nothing there.
        await server.setOffline(true)
        try await me.sync.signOut(now: t)
        await server.setOffline(false)
        #expect(try await me.store.contents().isEmpty)
        #expect(try await me.store.session() == nil)
        #expect(try await me.store.myProfile() == nil)
        #expect(try await me.store.feed(calendar: calendar).isEmpty)
        #expect(try await me.journal.contents() == journal)
        #expect(try await me.journal.visits().count == 3)
        #expect(try await ledger.visitLinks().count == links)
        #expect(try await ledger.entryCount() == spent)
        #expect(await server.rows(of: me.me).count == 2)
        #expect(try await me.sync.restore(now: t) == nil)

        // Signed out, nothing is queued, sent or read.
        try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p4")
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        #expect(try await me.sync.push(now: t).stoppedBy == .signedOut)
        await #expect(throws: SocialError.signedOut) { try await me.sync.pull(now: t) }

        // Signing in again takes up what the server already has: only the new visit goes up.
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        await server.forgetCalls()
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 1)
        #expect(try await me.sync.push(now: t).confirmed == 1)
        #expect(await server.calls.count == 3)
        #expect(await server.storedPaths().count { $0.hasPrefix(me.me.rawValue) } == 6)

        // Deleting the account needs the server. Until it answers nothing is erased.
        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await me.sync.deleteAccount() }
        #expect(try await me.store.session()?.handle == "me_test")
        #expect(try await me.store.outbox().count == 3)
        await server.setOffline(false)
        let journalNow = try await me.journal.contents()
        try await me.sync.deleteAccount()
        #expect(try await me.store.contents().isEmpty)
        #expect(try await me.store.session() == nil)
        #expect(try await me.journal.contents() == journalNow)
        #expect(try await me.journal.visits().count == 4)
        #expect(try await ledger.visitLinks().count == links)
        #expect(try await ledger.entryCount() == spent)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().count { $0.hasPrefix(me.me.rawValue) } == 0)
        try await asha.sync.pull(now: t)
        #expect(try await asha.store.friends().isEmpty)
        #expect(try await asha.store.contents().profiles.map(\.id) == [asha.me])
    }

    @Test("Nothing from the sample journal is ever queued, and the sample's social file is its own")
    func samplesStayHome() async throws {
        let server = ScriptedSocial(now: Fixture.now)
        let ledger = try LedgerVault.inMemory(now: Fixture.now).demo
        let sampleJournal = try await JournalVault.inMemory(now: Fixture.now).loadDemo(alongside: ledger, now: Fixture.now, calendar: calendar)
        let social = try SocialVault.inMemory(now: Fixture.now)
        let shelf = PhotoShelf()
        func join(_ sync: SocialSync, _ name: String) async throws {
            try await sync.signIn(with: .scripted(name), sharingEarlierVisits: true, now: t)
            try await sync.saveProfile(ProfileDraft(handle: "\(name)_test", displayName: name.capitalized, adultConfirmedAt: t, consentAt: t))
        }

        // The sample ledger's own pairing, as the app wires it.
        let sample = SocialSync(store: social.demo, backend: server, photos: shelf)
        try await join(sample, "guest")
        await server.forgetCalls()
        let visits = try await sampleJournal.visits()
        #expect(visits.count == 48 && visits.contains { $0.moment?.isSample == true && $0.audience == .friends })
        #expect(try await sample.noteAll(in: sampleJournal, now: t) == 0)
        for visit in visits {
            #expect(try await sample.note(visit.id, in: sampleJournal, now: t) == .notShared)
        }
        #expect(try await sample.push(now: t) == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)
        #expect(try await social.demo.outbox().isEmpty)

        // The pretend friends do show up, and one of them has been where the sample journal has.
        try await sample.pull(now: t)
        #expect(try await social.demo.feed(calendar: calendar).flatMap(\.items).count == 21)
        #expect(try await social.demo.friends().map(\.handle) == ["asha", "kabir", "meera_eats"])
        #expect(try await social.demo.badge().requestCount == 1)
        let kaapi = try #require(try await sampleJournal.place(DemoJournal.placeID("kaapi")))
        #expect(try await social.demo.companions(at: kaapi).map(\.profile.handle) == ["asha"])

        // Not in any other pairing either, and not a sample picture in a real journal.
        let real = SocialSync(store: social.personal, backend: server.phone("real"), photos: shelf)
        try await join(real, "real")
        #expect(try await real.noteAll(in: sampleJournal, now: t) == 0)
        let journal = try await JournalStore.fixture()
        var picture = Spots.photo()
        picture.fileName = "sample-chai.jpg"
        picture.thumbName = "sample-chai.jpg"
        let odd = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(16, 13), origin: .photo, moment: picture, now: t)
        #expect(odd.audience == .friends)
        #expect(try await real.note(odd.id, in: journal, now: t) == .notShared)
        try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(16, 14), origin: .photo, moment: Spots.photo("p2"), now: t)
        #expect(try await sample.noteAll(in: journal, now: t) == 0)
        #expect(try await real.noteAll(in: journal, now: t) == 1)
        #expect(try await social.personal.outbox().count == 1)
        #expect(try await social.demo.outbox().isEmpty)

        // Clearing the sample leaves the real file alone.
        try await social.clearDemo()
        #expect(try await social.demo.contents().isEmpty)
        #expect(try await social.personal.outbox().count == 1)
        #expect(try await social.personal.session()?.handle == "real_test")
        #expect(social.store(for: .demo).kind == .demo)
        #expect(social.store(for: .personal).kind == .personal)
    }

    @Test("The real account and the sample each have a file of their own, and what is kept survives a relaunch")
    func twoFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "daijin-social-vault-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let me = SocialSession(userID: .init(SocialPaths.uuid(named: "me")), handle: "me_test", displayName: "Me")
        do {
            let vault = try SocialVault(directory: directory, now: t)
            try await vault.personal.begin(me, sharingSince: nil, now: t)
            #expect(try await vault.demo.session() == nil)
        }
        for name in [SocialVault.personalFileName, SocialVault.demoFileName] {
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: name).path(percentEncoded: false)))
        }
        #expect(SocialVault.personalFileName == "social.sqlite" && SocialVault.demoFileName == "social-demo.sqlite")
        // Unlike the journal, nothing here needs a backup: the server and the journal have it all.
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let again = try SocialVault(directory: directory, now: t)
        #expect(try await again.personal.session() == me)
        #expect(try await again.demo.contents().isEmpty)
        // A file is never opened as the other kind.
        #expect(throws: JournalError.wrongJournalKind) {
            try SocialStore(url: directory.appending(path: SocialVault.demoFileName), kind: .personal, now: self.t)
        }
        // Someone else signing in leaves nothing of the one before.
        let other = SocialSession(userID: .init(SocialPaths.uuid(named: "other")))
        try await again.personal.begin(other, sharingSince: nil, now: t)
        #expect(try await again.personal.session() == other)
    }

    // MARK: - Screens

    @Test("The feed by week, who else has been to a place, requests, a friend's page, my profile and the badge")
    func queries() async throws {
        // A phone can point at a starter place only if the server was loaded with it.
        let seed = SeedPlace(id: "che_0042", name: "Made-up Meals", category: .restaurant, coordinate: Spots.mylapore.moved(north: 900), city: .chennai)
        let server = ScriptedSocial(now: Fixture.now, catalogue: SeedCatalogue(places: [seed]), cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let kabir = try await Handset.joined("kabir", on: server), chitra = try await Handset.joined("chitra", on: server)
        try await server.befriend(me, asha)
        try await kabir.sync.requestFriend(me.me, now: t)
        try await me.sync.requestFriend(chitra.me, now: t)

        // Her visits: the kiosk twice this week, a starter place and a brewery last week, and
        // another "Kaapi Kiosk" in another city before that.
        let namesake = Place(id: .init("namesake"), name: "Kaapi Kiosk", coordinate: City.bengaluru.centre, category: .cafe, origin: .manual, createdAt: t)
        try await asha.journal.upsertPlace(seed.place(now: t))
        try await asha.journal.upsertPlace(namesake)
        try await asha.visit(on: Fixture.date(16, 13), note: "Filter coffee", photo: "p1")
        try await asha.visit(on: Fixture.date(14, 9), note: "Idli", photo: "p2")
        try await asha.visit(at: seed.place(now: t), on: Fixture.date(12, 13), note: "Meals", photo: "p3")
        try await asha.visit(at: Spots.brewery, on: Fixture.date(12, 20), note: "Stout", photo: "p5", audience: .friends)
        try await asha.visit(at: namesake, on: Fixture.date(3, 13), note: "Dosa", photo: "p4")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)

        let feed = try await me.store.feed(calendar: calendar)
        #expect(feed.map { $0.items.map { $0.visit.note ?? "" } } == [["Filter coffee", "Idli"], ["Stout", "Meals"], ["Dosa"]])
        #expect(feed.first?.interval == Fixture.week && feed.map(\.interval.duration) == [604_800, 604_800, 604_800])
        #expect(feed.flatMap(\.items).allSatisfy { $0.author.handle == "asha_test" && $0.pawCount == 0 && $0.visit.photoPath != nil })
        #expect(try await me.store.feed(calendar: calendar, limit: 3).map(\.items.count) == [2, 1])
        // No amount anywhere in what a screen gets.
        #expect(WireWords.found(in: Mirror(reflecting: feed[0].items[0]).children.compactMap(\.label)).isEmpty)

        // "You've both been here": the same spot under the same name, or the same starter place under any name.
        let here = try await me.store.companions(at: Spots.kiosk)
        #expect(here.map(\.profile.handle) == ["asha_test"] && here.first?.visitCount == 2 && here.first?.lastVisitAt == Fixture.date(16, 13))
        #expect(here.first?.thumbPath?.hasSuffix("-t.jpg") == true)
        var renamed = seed.place(now: t)
        renamed.name = "Where we eat"
        #expect(try await me.store.companions(at: renamed).map(\.visitCount) == [1])
        #expect(try await me.store.companions(at: Spots.garage).isEmpty)
        #expect(try await me.store.companions(at: Spots.tiffin).isEmpty)

        // Requests each way, and what a profile shows before and after.
        let requests = try await me.store.requests()
        #expect(requests.incoming.map(\.profile.handle) == ["kabir_test"] && requests.outgoing.map(\.profile.handle) == ["chitra_test"])
        #expect(try await me.store.friendship(with: kabir.me)?.isRequestedByMe == false)
        let pending = try #require(try await me.store.friendPage(kabir.me))
        #expect(pending.friendship?.status == .pending && pending.places.isEmpty && pending.visits.isEmpty)
        let page = try #require(try await me.store.friendPage(asha.me))
        #expect(page.profile.displayName == "Asha" && page.friendship?.status == .accepted && page.visits.count == 5)
        #expect(page.places.map(\.name) == ["Kaapi Kiosk", "Hop Yard Brewing", "Made-up Meals", "Kaapi Kiosk"])
        #expect(page.places.allSatisfy { $0.coordinate != nil && $0.applePlaceID == nil })
        #expect(page.places.map(\.visitCount) == [2, 1, 1, 1] && page.places[2].place.reference.providerPlaceID == "che_0042")
        #expect(try await me.store.friendPage(.init("nobody")) == nil)

        // Me.
        var profile = try #require(try await me.store.myProfile())
        #expect(profile.session.handle == "me_test" && profile.friendCount == 1 && profile.sharedVisitCount == 0 && profile.waitingCount == 0)
        try await me.visit()
        try await me.sync.noteAll(in: me.journal, now: t)
        profile = try #require(try await me.store.myProfile())
        #expect(profile.sharedVisitCount == 1 && profile.waitingCount == 1)
        try await me.sync.push(now: t)
        try await me.sync.pull(now: t)
        profile = try #require(try await me.store.myProfile())
        #expect(profile.sharedVisitCount == 1 && profile.waitingCount == 0)
        #expect(try await me.store.feed(calendar: calendar).flatMap(\.items).count == 5)

        // The badge: requests waiting for me, and visits that became visible since I last looked.
        #expect(try await me.store.badge() == SocialBadge(requestCount: 1, newVisitCount: 5, newActivityCount: 1))
        try await me.store.markActivitySeen(now: t + 7_300)
        try await me.store.markFeedSeen(now: t + 7_300)
        #expect(try await me.store.badge() == SocialBadge(requestCount: 1, newVisitCount: 0))
        try await asha.visit(on: t - 1_800, note: "Just now", photo: "p6")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t + 14_402)
        #expect(try await me.store.badge() == SocialBadge(requestCount: 1, newVisitCount: 1))
        #expect(try await me.store.badge().total == 2)
        try await me.store.markFeedSeen(now: t + 14_500)
        try await me.sync.acceptFriend(kabir.me, now: t + 14_500)
        #expect(try await me.store.badge().total == 0)
        #expect(try await me.store.friends().map(\.handle) == ["asha_test", "kabir_test"])
    }

    @Test("What friends did: paws, wants and new friends, with a want apart from a paw, and a reported visit gone at once")
    func activityAndWants() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let own = try await me.visit(photo: "p1").id, mine = SocialPaths.remoteID(for: own)
        let hers = SocialPaths.remoteID(for: try await asha.visit(note: "Idli", photo: "p2").id)
        try await me.share()
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        try await asha.sync.pull(now: t)
        #expect(try await me.store.activity().map(\.kind) == [.friend])
        // The one who said yes is told nothing new.
        #expect(try await asha.store.activity().map(\.isNew) == [false])

        // Both on one visit, and taking one back leaves the other.
        try await asha.sync.setPaw(true, on: mine, now: t)
        try await asha.sync.setWant(true, on: mine, now: t)
        #expect(try await asha.sync.push(now: t).stoppedBy == nil)
        try await me.sync.pull(now: t)
        let told = try await me.store.activity()
        #expect(told.filter { $0.kind != .friend }.count == 2 && told.allSatisfy { $0.profile.id == asha.me && $0.isNew })
        #expect(told.first { $0.kind == .want }?.visit?.id == mine)
        #expect(try await me.store.badge().newActivityCount == 3)
        #expect(try await me.store.paws(on: own).map(\.id) == [asha.me])
        try await asha.sync.setPaw(false, on: mine, now: t)
        try await asha.sync.push(now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.store.activity().map(\.kind).contains(.paw) == false)
        #expect(try await me.store.activity().map(\.kind).contains(.want))
        try await me.store.markActivitySeen(now: t + 86_400)
        #expect(try await me.store.badge().newActivityCount == 0)

        #expect(try await me.feedNotes() == ["Idli"])
        try await me.sync.report(.visit(hers, reason: "Not a place"), now: t)
        #expect(try await me.feedNotes().isEmpty)
        #expect(try await me.store.companions(at: Spots.kiosk).isEmpty)
        #expect(try await me.store.friendPage(asha.me)?.visits.isEmpty == true)
        #expect(try await me.store.badge().newVisitCount == 0)

        // Still gone after signing out and in, and back for someone else on this phone.
        try await me.sync.signOut(now: t)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.feedNotes().isEmpty)
        try await me.sync.eraseEverything(keepingOwed: true)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.feedNotes() == ["Idli"])
    }

    @Test("Seen is as far as the last visit shown, and never goes back")
    func seenUpTo() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await me.store.markFeedSeen(now: t - 86_400)
        for (index, note) in ["Idli", "Vada", "Dosa"].enumerated() {
            try await asha.visit(note: note, photo: "p\(index)")
            try await asha.share()
            await server.advance(by: 600)
        }
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let times = try await me.store.feed(calendar: calendar).flatMap(\.items).map(\.visit.visibleAt).sorted()
        #expect(try await me.store.badge().newVisitCount == 3)
        try await me.store.markFeedSeen(now: times[0])
        #expect(try await me.store.badge().newVisitCount == 2)
        try await me.store.markFeedSeen(now: times[2])
        try await me.store.markFeedSeen(now: times[1])
        #expect(try await me.store.badge().newVisitCount == 0)
    }

    @Test("A profile picture is uploaded, shown to friends, and its old file goes")
    func profilePicture() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let file = try await me.shelf.uploads(forPhoto: "p1", thumb: "t1").thumb
        let first = try #require(try await me.sync.setAvatar(from: file).avatarPath)
        try await asha.sync.pull(now: t)
        #expect(try await asha.store.friends().first?.avatarPath == first)
        // Someone who only searched sees it too. A path nobody named stays out.
        let bala = try await Handset.joined("bala", on: server)
        await #expect(throws: SocialError.notFound) { try await bala.sync.photo(at: first) }
        #expect(try await bala.sync.findProfiles(handlePrefix: "me_test").first?.avatarPath == first)
        _ = try await bala.sync.photo(at: first)
        #expect(bala.hasCached(first))
        try await bala.sync.block(me.me, now: t)
        #expect(!bala.hasCached(first))
        let second = try #require(try await me.sync.setAvatar(from: file).avatarPath)
        let stored = await server.storedPaths()
        #expect(stored.contains(second) && !stored.contains(first))
        #expect(try await me.sync.setAvatar(from: nil).avatarPath == nil)
        #expect(try await me.store.myProfile()?.avatarPath == nil)
        #expect(await server.storedPaths().isEmpty)
    }
}
