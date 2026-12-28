import Foundation
import Testing
@testable import DaijinCore

@Suite("Plans, left notes, replies and favourites between phones (made-up people only)")
struct TogetherTests {
    private let t = Fixture.now
    private let kiosk = TogetherPlace(Spots.kiosk), garage = TogetherPlace(Spots.garage)

    private struct Three {
        let server: ScriptedSocial
        let me: Handset, asha: Handset, bala: Handset
    }

    /// Me, and two friends of mine who don't know each other.
    private func three() async throws -> Three {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server)
        let asha = try await Handset.joined("asha", on: server), bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        try await server.befriend(me, bala)
        for phone in [me, asha, bala] {
            try await phone.sync.pull(now: t)
            try await phone.store.markActivitySeen(now: t + 1)
        }
        await server.setNow(t + 60)
        return Three(server: server, me: me, asha: asha, bala: bala)
    }

    private func draft(for people: [Handset], in interval: TimeInterval = 2 * 86_400) -> PlanDraft {
        PlanDraft(startsAt: t + interval, options: [.init(spot: kiosk), .init(spot: garage)], people: people.map(\.me))
    }

    private func kinds(_ phone: Handset) async throws -> [SocialActivity.Kind] {
        try await phone.store.activity().filter(\.isNew).map(\.kind)
    }

    // MARK: - Plans

    @Test("A plan is asked, answered, voted on, settled and called off, and each side hears of it once")
    func planFromStartToEnd() async throws {
        let all = try await three()
        let draft = draft(for: [all.asha, all.bala])
        #expect(try await all.me.sync.send(.savePlan(draft), now: t) == .sent)
        let mine = try #require(try await all.me.store.plan(draft.id, now: t))
        #expect(mine.isMine && mine.myAnswer == .in && !mine.needsAnswer && !mine.isWaiting && mine.people.map(\.id) == [all.me.me, all.asha.me, all.bala.me])

        try await all.asha.sync.pull(now: t)
        let asked = try #require(try await all.asha.store.plans(now: t).first)
        #expect(asked.owner.id == all.me.me && asked.needsAnswer && asked.options.map(\.spot.name) == [Spots.kiosk.name, Spots.garage.name])
        #expect(try await kinds(all.asha) == [.planAsked])
        #expect(try await all.asha.store.badge().newActivityCount == 1)

        // Both say in and like the second place; one of them the first as well.
        try await all.asha.sync.send(.answerPlan(draft.id, .in, votes: draft.options.map(\.id)), now: t)
        try await all.bala.sync.send(.answerPlan(draft.id, .in, votes: [draft.options[1].id]), now: t)
        try await all.me.sync.pull(now: t)
        let answered = try #require(try await all.me.store.plan(draft.id, now: t))
        #expect(answered.options.map(\.voteCount) == [1, 2] && answered.leading?.id == draft.options[1].id && answered.going.count == 3)
        #expect(try await kinds(all.me) == [.planAnswered(.in), .planAnswered(.in)])

        try await all.me.sync.send(.settlePlan(draft.id, draft.options[1].id), now: t)
        try await all.asha.sync.pull(now: t)
        let settled = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(settled.status == .settled && settled.settled?.spot.name == Spots.garage.name && !settled.needsAnswer)
        #expect(try await kinds(all.asha).contains(.planSettled))
        // Said again with other places it is open again, and asks again.
        #expect(try await all.me.sync.send(.savePlan(self.draft(for: [all.asha]).with(id: draft.id)), now: t) == .sent)
        try await all.asha.sync.pull(now: t)
        let reopened = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(reopened.status == .open && reopened.settled == nil && reopened.needsAnswer && reopened.options.allSatisfy { $0.voteCount == 0 })

        try await all.me.sync.send(.cancelPlan(draft.id), now: t)
        #expect(try await all.me.store.plans(now: t).isEmpty)
        try await all.asha.sync.pull(now: t)
        let cancelled = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(cancelled.status == .cancelled && cancelled.options.isEmpty && cancelled.settled == nil)
        #expect(try await kinds(all.asha) == [.planCancelled])
        // It is gone a day after its time.
        #expect(try await all.asha.store.plans(now: draft.startsAt + SharedPlan.staysAfter + 1).isEmpty)
    }

    @Test("Those that wait for an answer come first, then by time, then what is over")
    func planOrder() async throws {
        let all = try await three()
        let soon = draft(for: [all.asha], in: 3_600), later = draft(for: [all.asha], in: 5 * 86_400), other = draft(for: [all.asha], in: 86_400)
        for one in [soon, later, other] { try await all.me.sync.send(.savePlan(one), now: t) }
        try await all.asha.sync.pull(now: t)
        try await all.asha.sync.send(.answerPlan(other.id, .out, votes: []), now: t)
        try await all.asha.sync.send(.answerPlan(soon.id, .in, votes: []), now: t)
        #expect(try await all.asha.store.plans(now: t).map(\.id) == [later.id, soon.id, other.id])
        #expect(try await all.asha.store.plans(now: t + 7_200).map(\.id) == [later.id, other.id, soon.id])
    }

    @Test("Another time or another place asks everyone again; a place taken off only loses its votes")
    func changingAPlan() async throws {
        let all = try await three()
        var draft = draft(for: [all.asha])
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        try await all.asha.sync.send(.answerPlan(draft.id, .in, votes: draft.options.map(\.id)), now: t)
        try await all.me.sync.pull(now: t)

        draft.options.removeLast()
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        var seen = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(seen.myAnswer == .in && seen.options.map(\.isVotedByMe) == [true])

        draft.startsAt += 3_600
        // The maker's phone says the same before the server does.
        await all.server.setOffline(true)
        #expect(try await all.me.sync.send(.savePlan(draft), now: t) == .waiting)
        #expect(try await all.me.store.plan(draft.id, now: t)?.going.map(\.id) == [all.me.me])
        await all.server.setOffline(false)
        try await all.me.sync.push(now: t)
        try await all.asha.sync.pull(now: t)
        seen = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(seen.needsAnswer && seen.startsAt == draft.startsAt && seen.options.map(\.voteCount) == [0])

        try await all.asha.sync.send(.answerPlan(draft.id, .in, votes: []), now: t)
        draft.options.append(.init(spot: TogetherPlace(Spots.brewery)))
        try await all.me.sync.send(.savePlan(draft), now: t)
        #expect(try await all.me.store.plan(draft.id, now: t)?.going.map(\.id) == [all.me.me])
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plan(draft.id, now: t)?.needsAnswer == true)
    }

    @Test("An answer given offline shows at once, the last one goes up, and once")
    func offlineAnswer() async throws {
        let all = try await three()
        let draft = draft(for: [all.asha])
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        await all.server.setOffline(true)
        #expect(try await all.asha.sync.send(.answerPlan(draft.id, .out, votes: []), now: t) == .waiting)
        #expect(try await all.asha.sync.send(.answerPlan(draft.id, .in, votes: [draft.options[0].id]), now: t) == .waiting)
        let shown = try #require(try await all.asha.store.plan(draft.id, now: t))
        #expect(shown.myAnswer == .in && shown.isWaiting && shown.options[0].isVotedByMe && !shown.needsAnswer)

        await all.server.setOffline(false)
        await all.server.forgetCalls()
        try await all.asha.sync.push(now: t)
        try await all.asha.sync.push(now: t)
        // The first may have been tried before the second was given. The server ends with the second.
        #expect(try await all.asha.store.waitingChanges().isEmpty)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(draft.id, now: t)?.people.last?.answer == .in)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plan(draft.id, now: t)?.isWaiting == false)
    }

    @Test("A plan made and called off offline never leaves the phone")
    func madeAndCalledOffOffline() async throws {
        let all = try await three()
        let draft = draft(for: [all.asha])
        _ = try await all.me.store.queue(.savePlan(draft), now: t)
        #expect(try await all.me.store.plans(now: t).count == 1)
        await all.server.forgetCalls()
        #expect(try await all.me.sync.send(.cancelPlan(draft.id), now: t) == .sent)
        #expect(try await all.me.store.waitingChanges().isEmpty)
        #expect(await all.server.calls.isEmpty)
        #expect(try await all.me.store.plans(now: t).isEmpty)
    }

    @Test("A change whose answer was lost is sent again and is there once", .timeLimit(.minutes(5)))
    func lostAnswers() async throws {
        let all = try await three()
        let plan = draft(for: [all.asha])
        let note = NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Try the podi")
        for change in [TogetherChange.savePlan(plan), .leaveNote(note)] {
            await all.server.loseReplies(next: 1)
            #expect(try await all.me.sync.send(change, now: t) == .waiting)
            try await all.me.sync.push(now: t)
            #expect(try await all.me.store.waitingChanges().isEmpty)
        }
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plans(now: t).map(\.id) == [plan.id])
        #expect(try await all.asha.store.notes().sealed.map(\.id) == [note.id])
        #expect(try await Set(kinds(all.asha)) == [.planAsked, .noteLeft])
    }

    @Test("What the server refuses is said, and no longer shows")
    func refused() async throws {
        let all = try await three()
        let draft = draft(for: [all.asha])
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        await all.server.setNow(draft.startsAt + 1)
        await #expect(throws: SocialError.refused) { try await all.asha.sync.send(.answerPlan(draft.id, .in, votes: []), now: t) }
        #expect(try await all.asha.store.plan(draft.id, now: t)?.myAnswer == nil)
        #expect(try await all.asha.store.waitingChanges().isEmpty)

        // One that waited, and is refused when nobody is looking at it, is told by the push.
        await all.server.setNow(t + 60)
        await all.server.setOffline(true)
        try await all.asha.sync.send(.answerPlan(draft.id, .out, votes: []), now: t)
        await all.server.setOffline(false)
        await all.server.setNow(draft.startsAt + 1)
        let outcome = try await all.asha.sync.push(now: t)
        #expect(outcome.dropped == [.answerPlan(draft.id, .out, votes: [])])
        #expect(try await all.asha.store.plan(draft.id, now: t)?.myAnswer == nil)
    }

    @Test("Someone who left stays out, even when the maker's phone says the old list again")
    func leaving() async throws {
        let all = try await three()
        var draft = draft(for: [all.asha, all.bala])
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        try await all.asha.sync.send(.leavePlan(draft.id), now: t)
        #expect(try await all.asha.store.plans(now: t).isEmpty)
        draft.options.removeLast()
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plans(now: t).isEmpty)
        #expect(try await all.me.store.plan(draft.id, now: t)?.people.map(\.id) == [all.me.me, all.bala.me])
    }

    @Test("Past a day's limit the server says so, and nothing is left behind")
    func limits() async throws {
        let all = try await three()
        var limits = ScriptedSocial.Limits()
        limits.notesPerDay = 1
        await all.server.setLimits(limits)
        try await all.me.sync.send(.leaveNote(NoteDraft(readerID: all.asha.me, spot: kiosk, text: "One")), now: t)
        await #expect(throws: SocialError.self) {
            try await all.me.sync.send(.leaveNote(NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Two")), now: t)
        }
        #expect(try await all.me.store.notes().left.map(\.text) == ["One"])
    }

    @Test("A change says whether the server has it, it waits, or it was refused")
    func deliveries() async throws {
        let all = try await three()
        #expect(await all.me.sync.deliver(.setFavourites([kiosk]), now: t) == .sent)
        let plan = draft(for: [all.asha])
        await all.server.setOffline(true)
        #expect(await all.me.sync.deliver(.savePlan(plan), now: t) == .waiting)
        await all.server.setOffline(false)
        #expect(try await all.me.sync.push(now: t).confirmed == 1)
        let nobody = PlanDraft(startsAt: t - 60, options: [.init(spot: kiosk)], people: [all.asha.me])
        #expect(await all.me.sync.deliver(.savePlan(nobody), now: t) == .failed(.refused))
        #expect(try await all.me.store.plans(now: t).map(\.id) == [plan.id])
        try await all.me.sync.signOut(now: t)
        #expect(await all.me.sync.deliver(.setFavourites([]), now: t) == .failed(.signedOut))
    }

    // MARK: - People out of sight

    @Test("Whoever the user hid is in none of a plan's lists, and the plan still says that they are there")
    func hiddenInAPlan() async throws {
        let all = try await three()
        let plan = PlanDraft(startsAt: t + 86_400, options: [.init(spot: kiosk)], people: [all.asha.me, all.bala.me])
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.asha.sync.pull(now: t)
        try await all.asha.sync.send(.answerPlan(plan.id, .in, votes: plan.options.map(\.id)), now: t)
        try await all.me.sync.pull(now: t)
        let before = try #require(try await all.me.store.plan(plan.id, now: t))
        #expect(before.isOn && before.hiddenCount == 0 && before.options[0].voters.map(\.id) == [all.asha.me])

        try await all.me.sync.report(.profile(all.asha.me, reason: "Pretending"), now: t)
        let shown = try #require(try await all.me.store.plan(plan.id, now: t))
        #expect(shown.people.map(\.id) == [all.me.me, all.bala.me] && shown.options[0].voters.isEmpty && shown.going.map(\.id) == [all.me.me])
        #expect(shown.hiddenIDs == [all.asha.me] && shown.hiddenCount == 1 && shown.hiddenGoingCount == 1)
        // Somebody else is coming, so it is on as before.
        #expect(shown.isOn)
        try await all.me.store.show(all.asha.me)
        #expect(try await all.me.store.plan(plan.id, now: t) == before)
    }

    @Test("Only the one who blocked is told that a blocked person is in somebody else's plan")
    func blockedInAPlan() async throws {
        let all = try await three()
        try await all.server.befriend(all.asha, all.bala)
        let plan = PlanDraft(startsAt: t + 86_400, options: [.init(spot: kiosk)], people: [all.me.me, all.bala.me])
        try await all.asha.sync.send(.savePlan(plan), now: t)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.hasBlockedPerson == false)

        // At once, even if the read that follows fails, and after it.
        await all.server.fail { call, _ in call == .changes ? .offline : nil }
        try await all.me.sync.block(all.bala.me, now: t)
        await all.server.fail(nil)
        for _ in 0..<2 {
            let mine = try #require(try await all.me.store.plan(plan.id, now: t))
            #expect(mine.hasBlockedPerson && mine.people.map(\.id) == [all.asha.me, all.me.me])
            try await all.me.sync.pull(now: t)
        }
        for phone in [all.asha, all.bala] {
            try await phone.sync.pull(now: t)
            #expect(try await phone.store.plan(plan.id, now: t)?.hasBlockedPerson == false)
        }
    }

    // MARK: - Notes

    @Test("A note is sealed until the reader has been there, and the writer hears only of the thanks")
    func noteFromStartToEnd() async throws {
        let all = try await three()
        let draft = NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Try the podi")
        try await all.me.sync.send(.leaveNote(draft), now: t)
        // The writer sees it at once. The reader hears of it two hours later: sooner, it would say where the writer is.
        #expect(try await all.me.store.notes().left.map(\.text) == ["Try the podi"])
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.notes() == NoteBox())
        #expect(try await kinds(all.asha).isEmpty)
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t)
        #expect(try await kinds(all.asha) == [.noteLeft])
        let sealed = try #require(try await all.asha.store.notes().sealed.first)
        #expect(sealed.text == nil && sealed.person.id == all.me.me && sealed.spot.name == Spots.kiosk.name)
        #expect(try await all.asha.store.notes(waitingAt: Spots.kiosk).map(\.id) == [draft.id])
        #expect(try await all.asha.store.notes(waitingAt: Spots.garage).isEmpty)
        // The words aren't on the reader's phone in any form.
        #expect(try await all.asha.store.writer.read { try String.fetchOne($0, sql: "SELECT answer FROM togetherAnswer") }?.contains("podi") == false)

        // Before the note, without a photo, and elsewhere: nothing opens.
        try await all.asha.visit(at: Spots.kiosk, on: t - 3_600)
        try await all.asha.visit(at: Spots.kiosk, on: t + 3_600, photo: nil)
        try await all.asha.visit(at: Spots.garage, on: t + 3_600, photo: "p2")
        #expect(try await all.asha.sync.openNotes(in: all.asha.journal, now: t + 4_000).isEmpty)

        // "Only me" opens it, offline too: the words come later.
        try await all.asha.visit(at: Spots.kiosk, on: t + 7_200, photo: "p3", audience: .onlyMe)
        await all.server.setOffline(true)
        #expect(try await all.asha.sync.openNotes(in: all.asha.journal, now: t + 7_300) == [draft.id])
        #expect(try await all.asha.store.notes().opened.map(\.state) == [.opening])
        await all.server.setOffline(false)
        try await all.asha.sync.push(now: t + 7_400)
        let opened = try #require(try await all.asha.store.notes().opened.first)
        #expect(opened.state == .opened && opened.text == "Try the podi")
        #expect(try await all.asha.sync.openNotes(in: all.asha.journal, now: t + 7_500).isEmpty)

        // The writer can't tell, on the phone or on the wire.
        try await all.me.sync.pull(now: t + 7_500)
        #expect(try await all.me.store.notes().left.map(\.state) == [.sealed])
        #expect(try await all.me.backend.together().notes.map(\.openedAt) == [nil])
        #expect(try await kinds(all.me).isEmpty)

        // Neither can they yet that they were thanked: it would say where the reader is.
        try await all.asha.sync.send(.thankNote(draft.id), now: t + 7_600)
        try await all.me.sync.pull(now: t + 7_600)
        #expect(try await all.me.store.notes().left.map(\.state) == [.sealed])
        #expect(try await kinds(all.me).isEmpty)
        await all.server.passTwoHours()
        try await all.me.sync.pull(now: t + 7_600)
        #expect(try await all.me.store.notes().left.map(\.state) == [.thanked])
        #expect(try await kinds(all.me) == [.noteThanked])
        #expect(try await all.asha.store.notes().opened.map(\.state) == [.thanked])

        try await all.me.sync.send(.removeNote(draft.id), now: t + 7_700)
        try await all.asha.sync.pull(now: t + 7_700)
        #expect(try await all.asha.store.notes() == NoteBox())
    }

    @Test("Which visits open a note")
    func opening() {
        let left = t
        func visit(_ place: Place? = Spots.kiosk, at date: Date, photo: Bool = true, isDeleted: Bool = false) -> Visit {
            var visit = Visit(
                placeID: place?.id, startedAt: date, origin: .photo, audience: .onlyMe, moment: photo ? Spots.photo() : nil, createdAt: date
            )
            if isDeleted { visit.deletedAt = date }
            return visit
        }
        #expect(NoteOpening.opens(kiosk, leftAt: left, with: visit(at: t + 1), at: Spots.kiosk))
        #expect(!NoteOpening.opens(kiosk, leftAt: left, with: visit(at: t), at: Spots.kiosk))
        #expect(!NoteOpening.opens(kiosk, leftAt: left, with: visit(at: t + 1, photo: false), at: Spots.kiosk))
        #expect(!NoteOpening.opens(kiosk, leftAt: left, with: visit(at: t + 1, isDeleted: true), at: Spots.kiosk))
        #expect(!NoteOpening.opens(kiosk, leftAt: left, with: visit(nil, at: t + 1), at: nil))
        #expect(!NoteOpening.opens(kiosk, leftAt: left, with: visit(Spots.tiffin, at: t + 1), at: Spots.tiffin))
        // The reader's own entry for the same shop, a few steps off.
        let theirs = Place(name: "kaapi  KIOSK", coordinate: Spots.mylapore.moved(east: 20), category: .cafe, origin: .manual, createdAt: t)
        #expect(NoteOpening.opens(kiosk, leftAt: left, with: visit(theirs, at: t + 1), at: theirs))
        // An Apple place by its identifier, whatever each of them calls it.
        let apple = Place(name: "Corner", coordinate: Spots.mylapore, category: .cafe, origin: .apple, appleID: "I1A2B3C", createdAt: t)
        var other = apple
        other.appleID = "I999"
        #expect(NoteOpening.opens(TogetherPlace(apple), leftAt: left, with: visit(apple, at: t + 1), at: apple))
        #expect(!NoteOpening.opens(TogetherPlace(other), leftAt: left, with: visit(apple, at: t + 1), at: apple))
    }

    // MARK: - Replies

    /// Asha's visit, on my phone, and its identifier.
    private func ashasVisit(_ all: Three) async throws -> SharedVisit.ID {
        let visit = try await all.asha.visit(on: Fixture.date(16, 13))
        try await all.asha.share()
        await all.server.passTwoHours()
        for phone in [all.me, all.asha, all.bala] { try await phone.sync.pull(now: t) }
        return try #require(try await all.asha.store.outboxRow(visit.id)).remoteID
    }

    @Test("Replies stay between the visit's author and one friend, in one thread each, unread until looked at")
    func replies() async throws {
        let all = try await three()
        try await all.server.befriend(all.asha, all.bala)
        let visit = try await ashasVisit(all)
        for phone in [all.asha, all.me] { try await phone.store.markActivitySeen(now: t + 3 * 3_600) }
        await all.server.setNow(t + 4 * 3_600)
        try await all.me.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: "Was it good?")), now: t)
        try await all.bala.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.bala.me, text: "Again?")), now: t)
        try await all.asha.sync.pull(now: t)
        let threads = try await all.asha.store.replyThreads(on: visit)
        #expect(threads.map(\.person.id) == [all.bala.me, all.me.me] && threads.map(\.unreadCount) == [1, 1])
        #expect(try await all.asha.store.unreadReplies() == [visit: 2])
        #expect(try await kinds(all.asha) == [.reply, .reply])
        // One friend never sees the other's.
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.replyThreads(on: visit).flatMap(\.lines).map(\.text) == ["Was it good?"])

        try await all.asha.store.markRepliesSeen(on: visit, with: all.me.me)
        #expect(try await all.asha.store.unreadReplies() == [visit: 1])
        #expect(try await kinds(all.asha) == [.reply])
        await all.server.setOffline(true)
        let answer = ReplyDraft(visitID: visit, guestID: all.me.me, text: "Very")
        try await all.asha.sync.send(.sendReply(answer), now: t + 4 * 3_600 + 60)
        let thread = try #require(try await all.asha.store.replyThreads(on: visit).first { $0.person.id == all.me.me })
        #expect(thread.lines.map(\.text) == ["Was it good?", "Very"] && thread.lines.map(\.isMine) == [false, true] && thread.lines.map(\.isWaiting) == [false, true])
        await all.server.setOffline(false)
        try await all.asha.sync.push(now: t)
        try await all.me.sync.pull(now: t)
        let mine = try #require(try await all.me.store.replyThreads(on: visit).first)
        #expect(mine.person.id == all.asha.me && mine.guestID == all.me.me && mine.lines.map(\.isNew) == [false, true])

        // Only the one who wrote a line can take it back.
        try await all.asha.sync.send(.removeReply(answer.id), now: t)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.replyThreads(on: visit).first?.lines.count == 1)
    }

    @Test("Past a day's limit replies written offline stay and go the day after")
    func manyReplies() async throws {
        let all = try await three()
        let visit = try await ashasVisit(all)
        var limits = ScriptedSocial.Limits()
        limits.repliesPerDay = 1
        await all.server.setLimits(limits)
        await all.server.setOffline(true)
        for text in ["One", "Two"] { try await all.me.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: text)), now: t) }
        await all.server.setOffline(false)
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome(confirmed: 1, waiting: 1))
        let lines = try await all.me.store.replyThreads(on: visit).flatMap(\.lines)
        #expect(Set(lines.map(\.text)) == ["One", "Two"] && lines.count { $0.isWaiting } == 1 && !lines.contains { $0.isNotSent })
        await all.server.advance(by: 86_400)
        #expect(try await all.me.sync.push(now: t + 86_400) == SocialSync.PushOutcome(confirmed: 1))
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.replyThreads(on: visit).flatMap(\.lines).count == 2)
    }

    @Test("A reply deleted while it waits for the next day's limit never goes up")
    func deletedOverTheLimit() async throws {
        let all = try await three()
        let visit = try await ashasVisit(all)
        var limits = ScriptedSocial.Limits()
        limits.repliesPerDay = 1
        await all.server.setLimits(limits)
        try await all.me.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: "One")), now: t)
        let second = ReplyDraft(visitID: visit, guestID: all.me.me, text: "Two")
        await all.server.setOffline(true)
        try await all.me.sync.send(.sendReply(second), now: t)
        await all.server.setOffline(false)
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome(waiting: 1))

        #expect(await all.me.sync.deliver(.removeReply(second.id), now: t) == .sent)
        #expect(try await all.me.store.waitingChanges().isEmpty)
        await all.server.advance(by: 86_400)
        #expect(try await all.me.sync.push(now: t + 86_400) == SocialSync.PushOutcome())
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.replyThreads(on: visit).flatMap(\.lines).map(\.text) == ["One"])
    }

    @Test("A reply the server refuses is kept as not sent, until it goes or is deleted")
    func refusedReply() async throws {
        let all = try await three()
        let visit = try await ashasVisit(all)
        func lines() async throws -> [ReplyThread.Line] { try await all.me.store.replyThreads(on: visit).flatMap(\.lines) }
        var limits = ScriptedSocial.Limits()
        limits.repliesPerDay = 0
        await all.server.setLimits(limits)
        let kind = ReplyDraft(visitID: visit, guestID: all.me.me, text: "Was it good?")
        #expect(await all.me.sync.deliver(.sendReply(kind), now: t) == .failed(.tooMany))
        #expect(try await lines().map(\.text) == ["Was it good?"])
        #expect(try await lines().allSatisfy { $0.isNotSent && !$0.isWaiting })
        #expect(try await all.me.store.myProfile()?.waitingCount == 0)
        // Nothing sends it by itself.
        await all.server.setLimits(.standard)
        await all.server.forgetCalls()
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome())
        #expect(await all.server.calls.isEmpty)
        #expect(await all.me.sync.retryReply(kind.id, now: t) == .sent)
        #expect(try await lines().allSatisfy { !$0.isNotSent })
        #expect(await all.me.sync.retryReply(kind.id, now: t) == .failed(.notFound))

        // Refused when nobody is looking, it is told by the push.
        let rude = ReplyDraft(visitID: visit, guestID: all.me.me, text: "what a moron")
        await all.server.setOffline(true)
        #expect(await all.me.sync.deliver(.sendReply(rude), now: t) == .waiting)
        await all.server.setOffline(false)
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome(refused: 1, refusedReplies: [rude]))
        #expect(try await lines().filter(\.isNotSent).map(\.id) == [rude.id])
        #expect(await all.me.sync.retryReply(rude.id, now: t) == .failed(.refused))
        #expect(try await lines().filter(\.isNotSent).map(\.id) == [rude.id])
        // Deleted, it is gone, and the server never hears of it.
        await all.server.forgetCalls()
        #expect(await all.me.sync.deliver(.removeReply(rude.id), now: t) == .sent)
        #expect(await all.server.calls.isEmpty)
        #expect(try await lines().map(\.id) == [kind.id])
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.replyThreads(on: visit).flatMap(\.lines).map(\.text) == ["Was it good?"])
    }

    @Test("Replies go with their visit, and nobody writes under one they can't see")
    func repliesNeedTheVisit() async throws {
        let all = try await three()
        let visit = try await ashasVisit(all)
        // Bala isn't Asha's friend.
        await #expect(throws: SocialError.notFound) {
            try await all.bala.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.bala.me, text: "Hello")), now: t)
        }
        try await all.me.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: "Hello")), now: t)
        let own = try #require(try await all.asha.journal.visits().first)
        try await all.asha.journal.deleteVisit(own.id, now: t)
        try await all.asha.share()
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.replyThreads(on: visit).isEmpty)
        #expect(try await all.me.backend.together().replies.isEmpty)
    }

    @Test("A reported note or reply leaves the screens of whoever reported it at once, and stays with its writer")
    func reports() async throws {
        let all = try await three()
        let note = NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Hello")
        try await all.me.sync.send(.leaveNote(note), now: t)
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.notes().sealed.count == 1)
        try await all.asha.sync.report(.note(note.id, reason: "Rude"), now: t)
        #expect(try await all.asha.store.notes() == NoteBox())
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.notes() == NoteBox())
        #expect(try await all.me.store.notes().left.count == 1)
    }

    // MARK: - Favourites

    @Test("Favourites keep their order, stop at four, and only friends see them")
    func favourites() async throws {
        let all = try await three()
        try await all.me.sync.send(.setFavourites([garage, kiosk]), now: t)
        try await all.me.sync.send(.setFavourites([kiosk, garage, TogetherPlace(Spots.brewery)]), now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.favourites(of: all.me.me).map(\.name) == [Spots.kiosk, Spots.garage, Spots.brewery].map(\.name))
        #expect(try await all.me.store.favourites(of: all.me.me).count == 3)
        #expect(try await all.bala.backend.together().favourites.count == 3)
        let stranger = try await Handset.joined("stranger", on: all.server)
        #expect(try await stranger.backend.together().favourites.isEmpty)
        await #expect(throws: SocialError.refused) { try await all.me.backend.send(.setFavourites(Array(repeating: self.kiosk, count: 5))) }
    }

    // MARK: - When people part

    @Test("Ending a friendship or blocking takes away what lies between the two, on both phones", arguments: [true, false])
    func parting(isBlock: Bool) async throws {
        let all = try await three()
        let shared = draft(for: [all.asha, all.bala]), hers = PlanDraft(startsAt: t + 86_400, options: [.init(spot: kiosk)], people: [all.me.me])
        let visit = try await ashasVisit(all)
        try await all.me.sync.send(.savePlan(shared), now: t)
        try await all.asha.sync.send(.savePlan(hers), now: t)
        try await all.me.sync.send(.leaveNote(NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Hello")), now: t)
        try await all.asha.sync.send(.leaveNote(NoteDraft(readerID: all.me.me, spot: kiosk, text: "Hello")), now: t)
        try await all.me.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: "Hello")), now: t)
        try await all.asha.sync.send(.setFavourites([kiosk]), now: t)
        await all.server.passTwoHours()
        for phone in [all.me, all.asha, all.bala] { try await phone.sync.pull(now: t) }
        #expect(try await all.me.store.plans(now: t).count == 2)
        #expect(try await all.me.store.notes().sealed.count == 1)
        // One that never went up is for nobody now.
        _ = try await all.me.store.queue(.leaveNote(NoteDraft(readerID: all.asha.me, spot: garage, text: "Later")), now: t)

        if isBlock { try await all.me.sync.block(all.asha.me, now: t) } else { try await all.me.sync.removeFriend(all.asha.me, now: t) }
        try await all.asha.sync.pull(now: t)
        #expect(try await all.me.store.waitingChanges().isEmpty)
        #expect(try await all.me.store.plans(now: t).map(\.id) == [shared.id])
        #expect(try await all.me.store.plans(now: t).first?.people.map(\.id) == [all.me.me, all.bala.me])
        #expect(try await all.asha.store.plans(now: t).map(\.id) == [hers.id])
        for phone in [all.me, all.asha] {
            #expect(try await phone.store.notes() == NoteBox())
            #expect(try await phone.store.replyThreads(on: visit).isEmpty)
            #expect(try await phone.backend.together().notes.isEmpty)
        }
        #expect(try await all.me.store.favourites(of: all.asha.me).isEmpty)
        // Someone else's plan is as it was.
        #expect(try await all.bala.store.plan(shared.id, now: t) != nil)
    }

    @Test("Someone suspended is gone for everyone and can't write, and comes back whole")
    func suspending() async throws {
        let all = try await three()
        let note = NoteDraft(readerID: all.me.me, spot: kiosk, text: "Hello")
        try await all.asha.sync.send(.leaveNote(note), now: t)
        await all.server.passTwoHours()
        await all.server.suspend(all.asha.me)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.notes() == NoteBox())
        #expect(try await all.me.store.friends().map(\.id) == [all.bala.me])
        await #expect(throws: SocialError.self) {
            try await all.asha.backend.send(.leaveNote(NoteDraft(readerID: all.me.me, spot: self.kiosk, text: "Again")))
        }
        await all.server.unsuspend(all.asha.me)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.friends().count == 2)
        #expect(try await all.me.store.notes().sealed.map(\.id) == [note.id])
    }

    @Test("Signing out and erasing leave nothing of it on the phone", arguments: [true, false])
    func nothingStays(isSignOut: Bool) async throws {
        let all = try await three()
        let visit = try await ashasVisit(all)
        try await all.me.sync.send(.savePlan(draft(for: [all.asha])), now: t)
        await all.server.setNow(t + 4 * 3_600)
        try await all.asha.sync.send(.sendReply(ReplyDraft(visitID: visit, guestID: all.me.me, text: "Hello")), now: t)
        try await all.me.sync.pull(now: t)
        try await all.me.store.markRepliesSeen(on: visit, with: all.asha.me)
        _ = try await all.me.store.queue(.setFavourites([kiosk]), now: t)
        if isSignOut { try await all.me.sync.signOut(now: t) } else { try await all.me.sync.eraseEverything() }
        for table in ["togetherAnswer", "togetherOutbox", "replySeen"] {
            #expect(try await all.me.store.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") } == 0, "\(table)")
        }
        #expect(try await all.me.store.plans(now: t).isEmpty)
    }

    @Test("A note taken back offline is still taken back when its writer signs in again, and by nobody else")
    func owedNote() async throws {
        let all = try await three()
        let note = NoteDraft(readerID: all.asha.me, spot: kiosk, text: "Hello")
        try await all.me.sync.send(.leaveNote(note), now: t)
        await all.server.passTwoHours()
        await all.server.setOffline(true)
        #expect(try await all.me.sync.send(.removeNote(note.id), now: t) == .waiting)
        try await all.me.sync.signOut(now: t)
        // An identifier is all that is kept.
        var left = try await all.me.store.contents()
        #expect(left.hasNoSession && !left.isEmpty && left.owedChanges == [.removeNote(note.id)])
        await all.server.setOffline(false)

        try await all.me.sync.signIn(with: .scripted("guest"), sharingEarlierVisits: false, now: t)
        try await all.me.sync.saveProfile(ProfileDraft(handle: "guest_test", displayName: "Guest", adultConfirmedAt: t, consentAt: t))
        await all.server.forgetCalls()
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome())
        #expect(await all.server.calls.isEmpty)
        try await all.me.sync.signOut(now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.notes().sealed.map(\.id) == [note.id])

        // Its writer again: the server still has it, and it doesn't show.
        try await all.me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.notes() == NoteBox())
        #expect(try await all.me.store.myProfile()?.waitingCount == 1)
        #expect(try await all.me.sync.push(now: t) == SocialSync.PushOutcome(confirmed: 1))
        left = try await all.me.store.contents()
        #expect(left.owedChanges.isEmpty)
        #expect(try await all.me.store.notes() == NoteBox())
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.notes() == NoteBox())
    }

    @Test("Deleting the account takes everything of it from everyone")
    func deletingTheAccount() async throws {
        let all = try await three()
        try await all.asha.sync.send(.savePlan(PlanDraft(startsAt: t + 86_400, options: [.init(spot: kiosk)], people: [all.me.me])), now: t)
        try await all.asha.sync.send(.leaveNote(NoteDraft(readerID: all.me.me, spot: kiosk, text: "Hello")), now: t)
        try await all.asha.sync.send(.setFavourites([kiosk]), now: t)
        await all.server.passTwoHours()
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.notes().sealed.count == 1)
        try await all.asha.sync.deleteAccount()
        try await all.me.sync.pull(now: t)
        let left = try await all.me.backend.together()
        #expect(left.plans.isEmpty && left.notes.isEmpty && left.favourites.isEmpty)
        #expect(try await all.me.store.plans(now: t).isEmpty)
    }

    @Test("Places I want that a friend wants as well")
    func sharedWants() async throws {
        let all = try await three()
        try await all.server.befriend(all.asha, all.bala)
        let visit = try await ashasVisit(all)
        try await all.bala.sync.setWant(true, on: visit, now: t)
        try await all.bala.sync.push(now: t)
        try await all.me.sync.pull(now: t)
        let wants = try await all.me.store.sharedWants(saved: [Spots.garage, Spots.kiosk])
        #expect(wants.map(\.place.id) == [Spots.kiosk.id] && wants.first?.friends.map(\.id) == [all.bala.me])
        // My own want isn't a friend's.
        try await all.me.sync.setWant(true, on: visit, now: t)
        #expect(try await all.me.store.sharedWants(saved: [Spots.kiosk]).first?.friends.count == 1)
        let ideas = try await all.me.store.planIdeas(for: [all.bala.me], own: [OwnPlace(place: Spots.kiosk, isWanted: true)])
        #expect(ideas.map(\.reason) == [.bothWant] && ideas.first?.own?.id == Spots.kiosk.id)
    }
}

private extension PlanDraft {
    func with(id: SharedPlan.ID) -> PlanDraft { PlanDraft(id: id, startsAt: startsAt, options: options, people: people) }
}
