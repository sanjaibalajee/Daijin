import DaijinCore
import Foundation

/// Plans, left notes, replies and favourites as last read, with what the user
/// did since already in them.
struct TogetherState: Equatable {
    /// Those that wait for an answer first, then what is coming, then what is over.
    var plans: [PlanItem] = []
    var notes = NoteBox()
    /// Lines not looked at yet, by visit.
    var unreadReplies: [SharedVisit.ID: Int] = [:]
    /// The user's own, up to four, in order.
    var favourites: [TogetherPlace] = []
    /// Places the user and a friend both want to go to.
    var sharedWants: [SharedWant] = []
}

/// What the screens read, and one function for each thing the user can do.
///
/// Each shows its change at once, sends it, and returns `true`, also when it
/// has to wait for a connection. `false` means that the server refused it: the
/// change is gone again and the reason has been said (`AppModel.problem`).
/// What goes to somebody returns a `Delivery`, so the page can say that it waits.
extension SocialModel {
    typealias Delivery = SocialSync.Delivery

    // MARK: - Reading

    var plans: [PlanItem] { together.plans }
    /// Plans that wait for the user's In or Can't.
    var plansToAnswer: [PlanItem] { plans.filter(\.needsAnswer) }
    var notes: NoteBox { together.notes }
    var favourites: [TogetherPlace] { together.favourites }
    var sharedWants: [SharedWant] { together.sharedWants }

    func plan(_ id: SharedPlan.ID) -> PlanItem? { plans.first { $0.id == id } }

    /// Sealed notes that going to this place would open.
    func notes(waitingAt place: Place) -> [NoteItem] { notes.sealed.filter { $0.spot.isSame(as: place) } }

    func unreadReplies(on visit: SharedVisit.ID) -> Int { together.unreadReplies[visit] ?? 0 }
    /// The same for one of the journal's own visits.
    func unreadReplies(on visit: Visit.ID) -> Int { unreadReplies(on: SocialPaths.remoteID(for: visit)) }

    /// What was said about a visit, one thread for each other person. Read it
    /// again when `revision` changes.
    func replies(on visit: SharedVisit.ID) async -> [ReplyThread] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.replyThreads(on: visit)) ?? []
    }

    func replies(on visit: Visit.ID) async -> [ReplyThread] { await replies(on: SocialPaths.remoteID(for: visit)) }

    /// A friend's favourites, in their order.
    func favourites(of id: SocialProfile.ID) async -> [TogetherPlace] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.favourites(of: id)) ?? []
    }

    /// Up to six places to propose to these friends, best first, each with why:
    /// in the town the user is around, or that of the first place.
    func planIdeas(for friends: [SocialProfile.ID], near first: TogetherPlace? = nil) async -> [PlanIdea] {
        guard phase == .ready, let line, let app else { return [] }
        await app.loadAtlas()
        let there = first.flatMap { spot in
            spot.city.map(Surroundings.city) ?? facts(SharedSpot(spot)).coordinate.flatMap { Surroundings(at: $0, atlas: app.atlas) }
        }
        var here = there
        if here == nil { here = await app.surroundings() }
        guard let here else { return [] }
        return (try? await line.store.planIdeas(for: friends, own: await ownPlaces(line), around: here, atlas: app.atlas)) ?? []
    }

    /// The plan a notice is about. The server names a line's after its plan,
    /// and the list of news after the line.
    func planPage(ofNotice name: String) -> TogetherRoute? {
        guard name.hasPrefix("plan.line.") else { return nil }
        let id = name.dropFirst("plan.line.".count)
        return plans.first { plan in plan.id.rawValue == id || plan.lines.contains { $0.id.rawValue == id } }.map { .plan($0.id) }
    }

    func readTogether(_ line: Line) async throws -> TogetherState {
        guard let me = try await line.store.session()?.userID else { return TogetherState() }
        let plans = try await line.store.plans(now: clock)
        keeper.keepUp(with: plans, inSample: line.kind == .demo)
        return TogetherState(
            plans: plans, notes: try await line.store.notes(),
            unreadReplies: try await line.store.unreadReplies(), favourites: try await line.store.favourites(of: me),
            sharedWants: try await line.store.sharedWants(saved: await journal(for: line)?.savedPlaces() ?? [])
        )
    }

    private func ownPlaces(_ line: Line) async -> [OwnPlace] {
        guard let journal = journal(for: line), let places = try? await journal.places(), let visits = try? await journal.visits(),
              let saved = try? await journal.savedPlaces() else { return [] }
        return OwnPlace.all(places: places, visits: visits, saved: saved)
    }

    // MARK: - Plans

    /// Makes a plan, or changes one of the user's own (`draft(of:)`). Another
    /// time or a new place asks everyone again, and any change to where or when
    /// opens a settled one again.
    @discardableResult
    func save(_ draft: PlanDraft) async -> Delivery {
        guard let line else { return .failed(.signedOut) }
        let own = await ownPlaces(line), inSample = line.kind == .demo
        var draft = draft
        for index in draft.options.indices { draft.options[index].spot = draft.options[index].spot.told(with: own) }
        // Whoever left before was asked too, and whoever the user took off now wasn't.
        let before = keeper.asked(to: draft.id, inSample: inSample)
        let present = plan(draft.id).map { Set($0.people.map(\.id) + $0.hiddenIDs) } ?? []
        let left = (before ?? []).filter { !present.contains($0) && !draft.people.contains($0) }
        keeper.setAsked(draft.people + left, to: draft.id, inSample: inSample)
        let delivery = await send(.savePlan(draft), [
            .refused: "Daijin couldn’t make that plan. Its time may have passed, or you made many today.",
            .notFound: "That’s no longer possible. A friend or a place in it is gone.",
        ])
        // Said again: a read on its way may have put back somebody the user just took off.
        keeper.setAsked(delivery.isKept ? draft.people + left : before, to: draft.id, inSample: inSample)
        return delivery
    }

    /// Friends who were asked to a plan of the user's own and took themselves out of it.
    func whoLeft(_ plan: PlanItem) -> [SocialProfile] {
        guard plan.canChange, !plan.isWaiting, let asked = keeper.asked(to: plan.id, inSample: isSample) else { return [] }
        let here = Set(plan.people.map(\.id) + plan.hiddenIDs)
        return shownFriends.filter { asked.contains($0.id) && !here.contains($0.id) }
    }

    /// Asks somebody who left once more. Nobody else hears of it.
    @discardableResult
    func askAgain(_ person: SocialProfile.ID, to plan: PlanItem) async -> Delivery {
        guard var draft = draft(of: plan), draft.people.count < SharedPlan.mostFriends else { return .failed(.refused) }
        if !draft.people.contains(person) { draft.people.append(person) }
        draft.again = [person]
        return await save(draft)
    }

    /// The plan as a draft, to change it, also a settled one. `nil` for one that
    /// isn't the user's, is over or was called off.
    func draft(of plan: PlanItem) -> PlanDraft? {
        guard plan.canChange else { return nil }
        return PlanDraft(
            id: plan.id, startsAt: plan.startsAt, options: plan.options.map { .init(id: $0.id, spot: $0.spot) },
            // Somebody hidden here stays asked: a list without them would take them out.
            people: (plan.people.map(\.id) + plan.hiddenIDs).filter { $0 != plan.owner.id }
        )
    }

    /// Says In or Can't, with the places the user would like. Saying it again changes it.
    @discardableResult
    func answer(_ plan: SharedPlan.ID, _ answer: SharedPlan.Answer, votes: [SharedPlan.Option.ID] = []) async -> Bool {
        await send(.answerPlan(plan, answer, votes: votes), [
            .refused: "This plan can’t be answered any more.", .notFound: "This plan is no longer there.",
        ]).isKept
    }

    /// Picks the place. Only whoever made the plan can.
    @discardableResult
    func settle(_ plan: SharedPlan.ID, on option: SharedPlan.Option.ID) async -> Bool {
        await send(.settlePlan(plan, option), [.refused: "This plan can’t be settled any more.", .notFound: "This plan is no longer there."]).isKept
    }

    /// Whoever made the plan calls it off. The others see that it was.
    @discardableResult
    func callOff(_ plan: SharedPlan.ID) async -> Bool { await send(.cancelPlan(plan)).isKept }

    /// Takes the user out of someone else's plan.
    @discardableResult
    func leave(_ plan: SharedPlan.ID) async -> Bool { await send(.leavePlan(plan)).isKept }

    // MARK: - Lines on a plan

    /// Writes to everybody on the plan. One the server won't take stays there as not sent.
    @discardableResult
    func say(_ text: String, in plan: SharedPlan.ID) async -> Delivery {
        await send(.sayInPlan(PlanLineDraft(planID: plan, text: text)), Self.lineWords)
    }

    private static let lineWords: [SocialError: String] = [.notFound: "This plan is no longer there."]

    /// Sends a line once more that the server refused, as it is.
    func retryLine(_ id: PlanLine.ID) async {
        guard let line else { return }
        if case .failed(let error) = await line.sync.retryLine(id, shown: { await self.reload() }) {
            tell(error, [.refused: "That line wasn’t accepted. Change it and try again.", .notFound: "This plan is no longer there."])
        }
        await reload()
    }

    /// Takes back a line the user wrote.
    @discardableResult
    func removeLine(_ id: PlanLine.ID) async -> Bool { await send(.removePlanLine(id)).isKept }

    // MARK: - Left notes

    /// Leaves a line at a place for one friend, who can read it once they have been there.
    @discardableResult
    func leaveNote(_ text: String, for friend: SocialProfile.ID, at spot: TogetherPlace) async -> Delivery {
        guard let line else { return .failed(.signedOut) }
        let draft = NoteDraft(readerID: friend, spot: spot.told(with: await ownPlaces(line)), text: text)
        return await send(.leaveNote(draft), [
            .refused: "That note wasn’t accepted. Change it and try again.", .notFound: "You can only leave notes for friends.",
        ])
    }

    /// Whether the note's writer sees a visit that opened it. Without one, thanks
    /// would tell them of something the user keeps to themselves.
    func writerSeesVisit(opening note: NoteItem) async -> Bool {
        guard let line, let journal = journal(for: line), let visits = try? await journal.visits(), let places = try? await journal.places() else { return false }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return visits.contains { visit in
            let place = visit.placeID.flatMap { byID[$0] }
            guard NoteOpening.opens(note.spot, leftAt: note.leftAt, with: visit, at: place) else { return false }
            return switch SharePolicy.audience(of: visit, at: place) {
            case .friends: true
            case .closeFriends: closeFriends.contains(note.person.id)
            case .onlyMe: false
            }
        }
    }

    /// Tells the writer that the note was read. Until then they don't know.
    @discardableResult
    func thank(for note: LeftNote.ID) async -> Bool { await send(.thankNote(note), [.notFound: "That note is no longer there."]).isKept }

    /// Takes back a note the user left, or removes one left for them.
    @discardableResult
    func remove(_ note: LeftNote.ID) async -> Bool { await send(.removeNote(note)).isKept }

    // MARK: - Replies

    /// Writes to the author of a friend's visit. Only they can read it.
    @discardableResult
    func reply(_ text: String, to item: FeedItem) async -> Delivery {
        guard let me else { return .failed(.signedOut) }
        return await send(.sendReply(ReplyDraft(visitID: item.id, guestID: me.session.userID, text: text)), Self.replyWords)
    }

    /// Writes back to a friend, on the user's own visit or on theirs.
    @discardableResult
    func reply(_ text: String, in thread: ReplyThread) async -> Delivery {
        await send(.sendReply(ReplyDraft(visitID: thread.visitID, guestID: thread.guestID, text: text)), Self.replyWords)
    }

    private static let replyWords: [SocialError: String] = [.notFound: "That visit is no longer there."]

    /// Sends a line once more that the server refused, as it is.
    func retryReply(_ id: VisitReply.ID) async {
        guard let line else { return }
        if case .failed(let error) = await line.sync.retryReply(id, now: clock, shown: { await self.reload() }) {
            tell(error, [.refused: "That reply wasn’t accepted. Change it and try again.", .notFound: "That visit is no longer there."])
        }
        await reload()
    }

    /// Takes back a line the user wrote.
    @discardableResult
    func removeReply(_ id: VisitReply.ID) async -> Bool { await send(.removeReply(id)).isKept }

    /// The thread is on screen, as far as it goes now. Nobody is told.
    func markSeen(_ thread: ReplyThread) async {
        guard thread.unreadCount > 0, let line else { return }
        try? await line.store.markRepliesSeen(on: thread.visitID, with: thread.person.id)
        await reload()
    }

    // MARK: - Favourites

    /// Up to four, in this order. An empty list clears them.
    @discardableResult
    func setFavourites(_ spots: [TogetherPlace]) async -> Bool {
        guard let line else { return false }
        let own = await ownPlaces(line)
        return await send(.setFavourites(spots.prefix(Favourite.most).map { $0.told(with: own) }), [
            .refused: "Daijin couldn’t keep those favourites. Try again.", .notFound: "One of those places is no longer there.",
        ]).isKept
    }

    // MARK: - Sending

    private func send(_ change: TogetherChange, _ words: [SocialError: String] = [:]) async -> Delivery {
        guard let line, phase == .ready else { return .failed(.signedOut) }
        let turn = turn
        let delivery = await line.sync.deliver(change, now: clock) { await self.reload() }
        if case .failed(let error) = delivery, self.turn == turn {
            // A line that wasn't accepted stays where it was written and says so there.
            switch change {
            case .sendReply where error == .refused, .sayInPlan where error == .refused: break
            default: tell(error, words)
            }
        }
        await reload()
        if delivery.isKept, line.kind == .demo, let server = line.backend as? ScriptedSocial, let me {
            // The pretend friends take a moment, as people do.
            Task {
                guard await SampleFriends.answer(change, on: server, as: me.session.userID), self.turn == turn else { return }
                await refresh(force: false)
            }
        }
        return delivery
    }

    /// Something from before that the server refused once it heard of it.
    func tellRefused(_ outcome: SocialSync.PushOutcome) {
        guard let first = outcome.dropped.first else {
            if !outcome.refusedReplies.isEmpty {
                app?.problem = "A reply couldn’t be sent. It’s still in its conversation."
            } else if !outcome.refusedLines.isEmpty {
                app?.problem = "A line couldn’t be sent. It’s still in its plan."
            } else if !outcome.refusedReactions.isEmpty {
                app?.problem = "That visit is no longer there."
            }
            return
        }
        // Nobody was asked by it after all. The next read says who is on the plan.
        for case .savePlan(let draft) in outcome.dropped { keeper.setAsked(nil, to: draft.id, inSample: isSample) }
        app?.problem = switch first {
        case .savePlan: "Your plan couldn’t be sent, so nobody was asked."
        case .answerPlan, .settlePlan, .cancelPlan, .leavePlan: "Your change to a plan came too late."
        case .sayInPlan, .removePlanLine: "That plan is no longer there."
        case .leaveNote: "Your note couldn’t be left."
        case .openNote, .thankNote, .removeNote: "That note is no longer there."
        case .sendReply, .removeReply: "Your reply couldn’t be sent."
        case .setFavourites: "Your favourites couldn’t be kept."
        }
    }
}

extension SocialSync.Delivery {
    /// The server has it, or it goes as soon as it can.
    var isKept: Bool { if case .failed = self { false } else { true } }

    /// Whether words that were written still stand where they were written, sent
    /// or as not sent. If not, they go back into the field.
    var keepsWords: Bool {
        switch self {
        case .sent, .waiting: true
        // Gone from there, or never written down.
        case .failed(.notFound), .failed(.signedOut), .failed(.offline): false
        case .failed: true
        }
    }
}
