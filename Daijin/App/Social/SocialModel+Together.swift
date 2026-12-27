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
extension SocialModel {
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

    /// Up to six places to propose to these friends, best first, each with why.
    func planIdeas(for friends: [SocialProfile.ID], in city: City? = nil) async -> [PlanIdea] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.planIdeas(for: friends, own: await ownPlaces(line), in: city)) ?? []
    }

    func readTogether(_ line: Line) async throws -> TogetherState {
        guard let me = try await line.store.session()?.userID else { return TogetherState() }
        return TogetherState(
            plans: try await line.store.plans(now: clock), notes: try await line.store.notes(),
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

    /// Makes a plan, or changes one of the user's own that is still open
    /// (`PlanDraft(startsAt:options:people:)`, `PlanDraft(plan)`). Another time
    /// asks everyone again.
    @discardableResult
    func save(_ draft: PlanDraft) async -> Bool {
        guard let line else { return false }
        let own = await ownPlaces(line)
        var draft = draft
        for index in draft.options.indices { draft.options[index].spot = draft.options[index].spot.told(with: own) }
        return await send(.savePlan(draft), [
            .refused: "Daijin couldn’t make that plan. Its time may have passed, or you made many today.",
            .notFound: "That’s no longer possible. A friend or a place in it is gone.",
        ])
    }

    /// The plan as a draft, to change it. `nil` for one that isn't the user's or isn't open.
    func draft(of plan: PlanItem) -> PlanDraft? {
        guard plan.isMine, plan.status == .open else { return nil }
        return PlanDraft(
            id: plan.id, startsAt: plan.startsAt, options: plan.options.map { .init(id: $0.id, spot: $0.spot) },
            people: plan.people.map(\.id).filter { $0 != plan.owner.id }
        )
    }

    /// Says In or Can't, with the places the user would like. Saying it again changes it.
    @discardableResult
    func answer(_ plan: SharedPlan.ID, _ answer: SharedPlan.Answer, votes: [SharedPlan.Option.ID] = []) async -> Bool {
        await send(.answerPlan(plan, answer, votes: votes), [
            .refused: "This plan can’t be answered any more.", .notFound: "This plan is no longer there.",
        ])
    }

    /// Picks the place. Only whoever made the plan can.
    @discardableResult
    func settle(_ plan: SharedPlan.ID, on option: SharedPlan.Option.ID) async -> Bool {
        await send(.settlePlan(plan, option), [.refused: "This plan can’t be settled any more.", .notFound: "This plan is no longer there."])
    }

    /// Whoever made the plan calls it off. The others see that it was.
    @discardableResult
    func callOff(_ plan: SharedPlan.ID) async -> Bool { await send(.cancelPlan(plan)) }

    /// Takes the user out of someone else's plan.
    @discardableResult
    func leave(_ plan: SharedPlan.ID) async -> Bool { await send(.leavePlan(plan)) }

    // MARK: - Left notes

    /// Leaves a line at a place for one friend, who can read it once they have been there.
    @discardableResult
    func leaveNote(_ text: String, for friend: SocialProfile.ID, at spot: TogetherPlace) async -> Bool {
        guard let line else { return false }
        let draft = NoteDraft(readerID: friend, spot: spot.told(with: await ownPlaces(line)), text: text)
        return await send(.leaveNote(draft), [
            .refused: "That note wasn’t accepted. Change it and try again.", .notFound: "You can only leave notes for friends.",
        ])
    }

    /// Tells the writer that the note was read. Until then they don't know.
    @discardableResult
    func thank(for note: LeftNote.ID) async -> Bool { await send(.thankNote(note), [.notFound: "That note is no longer there."]) }

    /// Takes back a note the user left, or removes one left for them.
    @discardableResult
    func remove(_ note: LeftNote.ID) async -> Bool { await send(.removeNote(note)) }

    // MARK: - Replies

    /// Writes to the author of a friend's visit. Only they can read it.
    @discardableResult
    func reply(_ text: String, to item: FeedItem) async -> Bool {
        guard let me else { return false }
        return await send(.sendReply(ReplyDraft(visitID: item.id, guestID: me.session.userID, text: text)), Self.replyWords)
    }

    /// Writes back to a friend, on the user's own visit or on theirs.
    @discardableResult
    func reply(_ text: String, in thread: ReplyThread) async -> Bool {
        await send(.sendReply(ReplyDraft(visitID: thread.visitID, guestID: thread.guestID, text: text)), Self.replyWords)
    }

    private static let replyWords: [SocialError: String] = [
        .refused: "That reply wasn’t accepted. Change it and try again.", .notFound: "That visit is no longer there.",
    ]

    /// Takes back a line the user wrote.
    @discardableResult
    func removeReply(_ id: VisitReply.ID) async -> Bool { await send(.removeReply(id)) }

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
        ])
    }

    // MARK: - Sending

    private func send(_ change: TogetherChange, _ words: [SocialError: String] = [:]) async -> Bool {
        guard let line, phase == .ready else { return false }
        let turn = turn, now = clock
        let isDone = await attempt(words) { sync in
            try await sync.send(change, now: now) { await self.reload() }
        }
        await reload()
        if isDone, line.kind == .demo, let server = line.backend as? ScriptedSocial, let me {
            // The pretend friends take a moment, as people do.
            Task {
                guard await SampleFriends.answer(change, on: server, as: me.session.userID), self.turn == turn else { return }
                await refresh(force: false)
            }
        }
        return isDone
    }

    /// Something said offline that the server refused once it heard of it.
    func tellDropped(_ dropped: [TogetherChange]) {
        guard let first = dropped.first else { return }
        app?.problem = switch first {
        case .savePlan: "Your plan couldn’t be sent, so nobody was asked."
        case .answerPlan, .settlePlan, .cancelPlan, .leavePlan: "Your change to a plan came too late."
        case .leaveNote: "Your note couldn’t be left."
        case .openNote, .thankNote, .removeNote: "That note is no longer there."
        case .sendReply, .removeReply: "Your reply couldn’t be sent."
        case .setFavourites: "Your favourites couldn’t be kept."
        }
    }
}
