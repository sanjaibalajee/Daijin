import Foundation
import Testing
@testable import DaijinCore

@Suite("Lines on a plan, moving a settled one, asking again and muted friends (made-up people only)")
struct PlanLinesTests {
    private let t = Fixture.now
    private let kiosk = TogetherPlace(Spots.kiosk), garage = TogetherPlace(Spots.garage)

    private struct Three {
        let server: ScriptedSocial
        let me: Handset, asha: Handset, bala: Handset
        var phones: [Handset] { [me, asha, bala] }
    }

    /// Me, and two friends of mine who don't know each other.
    private func three(limits: ScriptedSocial.Limits = .init()) async throws -> Three {
        let server = ScriptedSocial(now: t, cast: .none, limits: limits)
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

    private func draft(for people: [Handset]) -> PlanDraft {
        PlanDraft(startsAt: t + 2 * 86_400, options: [.init(spot: kiosk), .init(spot: garage)], people: people.map(\.me))
    }

    /// A plan of mine with both, on every phone.
    private func planned(_ all: Three) async throws -> PlanDraft {
        let draft = draft(for: [all.asha, all.bala])
        try await all.me.sync.send(.savePlan(draft), now: t)
        try await all.asha.sync.pull(now: t)
        try await all.bala.sync.pull(now: t)
        return draft
    }

    private func news(_ phone: Handset, _ kind: SocialActivity.Kind) async throws -> SocialActivity? {
        try await phone.store.activity().first { $0.kind == kind && $0.isNew }
    }

    // MARK: - Lines

    @Test("What somebody writes on a plan reaches everybody on it, is told once a plan, and can be taken back")
    func lines() async throws {
        let all = try await three()
        let plan = try await planned(all)
        let late = PlanLineDraft(planID: plan.id, text: " Running late ")
        #expect(try await all.asha.sync.send(.sayInPlan(late), now: t) == .sent)
        #expect(try await all.asha.store.plan(plan.id, now: t)?.lines.map(\.isMine) == [true])
        for phone in [all.me, all.bala] {
            try await phone.sync.pull(now: t)
            // Bala doesn't know Asha, and still sees who it was.
            let line = try #require(try await phone.store.plan(plan.id, now: t)?.lines.first)
            #expect(line.text == "Running late" && line.author?.id == all.asha.me && !line.isMine && !line.isWaiting && !line.isNotSent)
            #expect(try await news(phone, .planLine)?.profile.id == all.asha.me)
        }
        #expect(try await all.me.store.activity().first { $0.kind == .planLine }?.kind.notice == .plans)

        let here = PlanLineDraft(planID: plan.id, text: "At the door")
        try await all.asha.sync.send(.sayInPlan(here), now: t)
        // Said again after its answer was lost, it is there once.
        try await all.asha.backend.send(.sayInPlan(here))
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.lines.map(\.text) == ["Running late", "At the door"])
        #expect(try await all.me.store.activity().filter { $0.kind == .planLine }.map { $0.plan?.lines.last?.text } == ["At the door"])

        try await all.asha.sync.send(.removePlanLine(here.id), now: t)
        // Nobody takes back what somebody else said.
        try await all.me.backend.send(.removePlanLine(late.id))
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.lines.map(\.id) == [late.id])
    }

    @Test("Written offline, a line shows as waiting and goes up after its plan")
    func offline() async throws {
        let all = try await three()
        let plan = draft(for: [all.asha]), line = PlanLineDraft(planID: plan.id, text: "Table for two?")
        await all.server.setOffline(true)
        #expect(try await all.me.sync.send(.savePlan(plan), now: t) == .waiting)
        #expect(try await all.me.sync.send(.sayInPlan(line), now: t) == .waiting)
        #expect(try await all.me.store.plan(plan.id, now: t)?.lines.map(\.isWaiting) == [true])
        await all.server.setOffline(false)
        try await all.me.sync.push(now: t, force: true)
        #expect(try await all.me.store.waitingChanges().isEmpty)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plan(plan.id, now: t)?.lines.map(\.text) == ["Table for two?"])
    }

    @Test("A line the server refuses stays as not sent, whole, until it is sent again or done away with")
    func refused() async throws {
        let all = try await three()
        let plan = try await planned(all)
        let word = try #require(ScriptedSocial.blockedWords.sorted().first)
        let rude = PlanLineDraft(planID: plan.id, text: "So \(word)"), long = PlanLineDraft(planID: plan.id, text: String(repeating: "🇮🇳", count: 101))
        for line in [rude, long] {
            await #expect(throws: SocialError.refused) { try await all.asha.sync.send(.sayInPlan(line), now: t) }
            let shown = try #require(try await all.asha.store.plan(plan.id, now: t)?.lines.last)
            #expect(shown.isNotSent && !shown.isWaiting && shown.text == line.text)
            #expect(await all.asha.sync.retryLine(line.id) == .failed(.refused))
            #expect(try await all.asha.sync.send(.removePlanLine(line.id), now: t) == .sent)
            #expect(try await all.asha.store.plan(plan.id, now: t)?.lines.isEmpty == true)
        }
        // One nobody looked at is said by the run that sent it.
        await all.server.setOffline(true)
        try await all.asha.sync.send(.sayInPlan(rude), now: t)
        await all.server.setOffline(false)
        let outcome = try await all.asha.sync.push(now: t, force: true)
        #expect(outcome.refusedLines == [rude] && outcome.refused == 1 && outcome.dropped.isEmpty)
    }

    @Test("A reported line is gone from the phone it was reported on, and whoever isn't on the plan reads and writes nothing")
    func reportedAndLeft() async throws {
        let all = try await three()
        let plan = try await planned(all)
        let line = PlanLineDraft(planID: plan.id, text: "Bring cash")
        try await all.asha.sync.send(.sayInPlan(line), now: t)
        try await all.me.sync.pull(now: t)
        try await all.me.sync.report(.planLine(line.id, reason: "Rude"), now: t)
        #expect(await all.server.reportCounts(about: all.asha.me).all == 1)
        #expect(try await all.me.store.plan(plan.id, now: t)?.lines.isEmpty == true)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.lines.isEmpty == true)
        try await all.bala.sync.pull(now: t)
        #expect(try await all.bala.store.plan(plan.id, now: t)?.lines.count == 1)

        try await all.bala.sync.send(.leavePlan(plan.id), now: t)
        #expect(try await all.bala.backend.together().plans.isEmpty)
        await #expect(throws: SocialError.notFound) { try await all.bala.backend.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Hello"))) }

        // Called off, it can still be talked about. A day after its time it can't.
        try await all.me.sync.send(.cancelPlan(plan.id), now: t)
        try await all.asha.backend.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Next week then")))
        await all.server.setNow(plan.startsAt + SharedPlan.staysAfter + 1)
        await #expect(throws: SocialError.refused) { try await all.asha.backend.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Still there?"))) }
    }

    @Test("Lines have a day's worth, and a blocked person's are gone")
    func limitsAndBlocks() async throws {
        var limits = ScriptedSocial.Limits()
        limits.planLinesPerDay = 1
        let all = try await three(limits: limits)
        let plan = try await planned(all)
        try await all.asha.sync.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Running late")), now: t)
        await #expect(throws: SocialError.tooMany) { try await all.asha.backend.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Very late"))) }
        try await all.bala.sync.pull(now: t)
        #expect(try await all.bala.store.plan(plan.id, now: t)?.lines.count == 1)
        try await all.bala.sync.block(all.asha.me, now: t)
        #expect(try await all.bala.store.plan(plan.id, now: t)?.lines.isEmpty == true)
        try await all.bala.sync.pull(now: t)
        #expect(try await all.bala.store.plan(plan.id, now: t)?.lines.isEmpty == true)
    }

    // MARK: - Moving, and asking again

    @Test("A settled plan with another time is open again, and everybody is asked again")
    func movingASettledPlan() async throws {
        let all = try await three()
        var plan = try await planned(all)
        try await all.asha.sync.send(.answerPlan(plan.id, .in, votes: [plan.options[0].id]), now: t)
        try await all.me.sync.send(.settlePlan(plan.id, plan.options[0].id), now: t)
        try await all.me.sync.pull(now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.canChange == true)
        #expect(try await all.asha.store.plan(plan.id, now: t)?.wasMoved == false)

        plan.startsAt += 3_600
        await all.server.setOffline(true)
        try await all.me.sync.send(.savePlan(plan), now: t)
        // The maker's phone says the same before the server does.
        var mine = try #require(try await all.me.store.plan(plan.id, now: t))
        #expect(mine.status == .open && mine.settled == nil && mine.going.map(\.id) == [all.me.me])
        await all.server.setOffline(false)
        try await all.me.sync.push(now: t, force: true)
        try await all.me.sync.pull(now: t)
        mine = try #require(try await all.me.store.plan(plan.id, now: t))
        #expect(mine.status == .open && mine.startsAt == plan.startsAt && mine.going.map(\.id) == [all.me.me])
        try await all.asha.sync.pull(now: t)
        let hers = try #require(try await all.asha.store.plan(plan.id, now: t))
        #expect(hers.status == .open && hers.needsAnswer && hers.wasMoved && hers.startsAt == plan.startsAt)
        #expect(try await news(all.asha, .planAsked) != nil)
    }

    @Test("Somebody who left is asked again when the maker puts them back, and not by an older copy of the plan", arguments: [false, true])
    func askingAgain(isSettled: Bool) async throws {
        let all = try await three()
        let plan = try await planned(all)
        if isSettled { try await all.me.sync.send(.settlePlan(plan.id, plan.options[0].id), now: t) }
        try await all.asha.sync.send(.leavePlan(plan.id), now: t)
        // Not read yet: the maker's phone says the list it had.
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.plans(now: t).isEmpty)

        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.plan(plan.id, now: t)?.people.map(\.id) == [all.me.me, all.bala.me])
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.asha.sync.pull(now: t)
        let again = try #require(try await all.asha.store.plan(plan.id, now: t))
        #expect(again.needsAnswer && again.status == (isSettled ? .settled : .open))
        #expect(try await news(all.asha, .planAsked) != nil)
        try await all.me.sync.pull(now: t)
        #expect(try await Set(all.me.store.plan(plan.id, now: t)?.people.map(\.id) ?? []) == [all.me.me, all.asha.me, all.bala.me])
    }

    @Test("One more friend is asked to a settled plan and taken off again, and it stays settled")
    func askingOneMore() async throws {
        let all = try await three()
        var plan = draft(for: [all.asha])
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.me.sync.send(.settlePlan(plan.id, plan.options[0].id), now: t)
        try await all.me.sync.pull(now: t)
        plan.people.append(all.bala.me)
        try await all.me.sync.send(.savePlan(plan), now: t)
        #expect(try await Set(all.me.store.plan(plan.id, now: t)?.people.map(\.id) ?? []) == [all.me.me, all.asha.me, all.bala.me])
        try await all.bala.sync.pull(now: t)
        let his = try #require(try await all.bala.store.plan(plan.id, now: t))
        #expect(his.needsAnswer && his.status == .settled)

        // And taken off again.
        plan.people = [all.asha.me]
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.me.sync.pull(now: t)
        let mine = try #require(try await all.me.store.plan(plan.id, now: t))
        #expect(mine.status == .settled && Set(mine.people.map(\.id)) == [all.me.me, all.asha.me])
        try await all.bala.sync.pull(now: t)
        #expect(try await all.bala.store.plans(now: t).isEmpty)
    }

    // MARK: - Muted

    @Test("Nothing a muted friend does is told, but that a plan the user is on has another time, or is off")
    func muted() async throws {
        let all = try await three()
        var plan = try await planned(all)
        try await all.asha.store.markActivitySeen(now: t + 3_600)
        await all.server.setNow(t + 4_000)
        try await all.asha.store.setMuted(true, all.me.me, now: t)
        try await all.me.sync.send(.savePlan(draft(for: [all.asha])), now: t)
        try await all.me.sync.send(.sayInPlan(PlanLineDraft(planID: plan.id, text: "Bring cash")), now: t)
        try await all.asha.sync.pull(now: t)
        let quiet = try await all.asha.store.activity().filter(\.isNew)
        // In the list, and in no notice or number.
        #expect(Set(quiet.map(\.kind)) == [.planAsked, .planLine] && quiet.allSatisfy { $0.isMuted && !$0.isTold })
        #expect(try await all.asha.store.badge().newActivityCount == 0)

        plan.startsAt += 3_600
        try await all.me.sync.send(.savePlan(plan), now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.activity().filter(\.isTold).map { $0.plan?.id } == [plan.id])
        #expect(try await all.asha.store.badge().newActivityCount == 1)
        try await all.me.sync.send(.cancelPlan(plan.id), now: t)
        try await all.asha.sync.pull(now: t)
        #expect(try await all.asha.store.activity().filter(\.isTold).map(\.kind) == [.planCancelled])

        // Heard again, all of it counts.
        try await all.asha.store.setMuted(false, all.me.me, now: t)
        #expect(try await all.asha.store.activity().filter(\.isNew).allSatisfy(\.isTold))
    }

    // MARK: - A notice about an older reply

    @Test("A reply leads to its conversation, also when it is no longer the newest")
    func replyThread() async throws {
        let all = try await three()
        let visit = try await all.me.visit()
        try await all.me.share()
        await all.server.passTwoHours()
        try await all.asha.sync.pull(now: t)
        let remote = SocialPaths.remoteID(for: visit.id)
        let first = ReplyDraft(visitID: remote, guestID: all.asha.me, text: "Was it good?"), second = ReplyDraft(visitID: remote, guestID: all.asha.me, text: "And the vada?")
        for reply in [first, second] { try await all.asha.sync.send(.sendReply(reply), now: t) }
        try await all.me.sync.pull(now: t)
        for id in [first.id, second.id] {
            let thread = try #require(try await all.me.store.replyThread(containing: id))
            #expect(thread.person.id == all.asha.me && thread.visitID == remote && thread.lines.count == 2)
        }
        try await all.asha.sync.send(.removeReply(first.id), now: t)
        try await all.me.sync.pull(now: t)
        #expect(try await all.me.store.replyThread(containing: first.id) == nil)
        #expect(try await all.me.store.replyThread(containing: second.id) != nil)
    }
}
