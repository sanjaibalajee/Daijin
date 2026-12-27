import Foundation

// Plans, left notes, replies and favourites on the pretend server, by the
// rules of `backend/supabase/migrations/…_together.sql`.

/// What the server holds of them.
struct TogetherWorld {
    /// A place as it was named to the server, with what is kept only at an Apple place.
    struct Spot: Hashable {
        var placeID: SharedPlace.ID
        var label: String?
        var coordinate: Coordinate?
    }

    struct PlanRow {
        struct Option {
            var id: SharedPlan.Option.ID
            var spot: Spot
        }

        struct Person {
            var id: SocialProfile.ID
            var answer: SharedPlan.Answer?
            var votes: Set<SharedPlan.Option.ID> = []
            var askedAt: Date
            var answeredAt: Date?
            /// They took themselves out. The row stays, so an old copy of the
            /// plan from its maker's phone can't put them back.
            var leftAt: Date?
        }

        var owner: SocialProfile.ID
        var startsAt: Date
        var status = SharedPlan.Status.open
        var settled: SharedPlan.Option.ID?
        var updatedAt: Date
        var options: [Option] = []
        var people: [Person] = []
    }

    struct NoteRow {
        var author: SocialProfile.ID
        var reader: SocialProfile.ID
        var spot: Spot
        var text: String
        var createdAt: Date
        var openedAt: Date?
        var thankedAt: Date?
    }

    struct ReplyRow {
        var visit: SharedVisit.ID
        /// Whose visit it is.
        var author: SocialProfile.ID
        var guest: SocialProfile.ID
        var sender: SocialProfile.ID
        var text: String
        var createdAt: Date
    }

    /// A note that was read, or a reply, since taken back. Whoever got it can still report it.
    struct RemovedLine {
        var type: SocialReport.TargetType
        var id: String
        var author: SocialProfile.ID
        var reader: SocialProfile.ID
        var at: Date
    }

    var plans: [SharedPlan.ID: PlanRow] = [:]
    var notes: [LeftNote.ID: NoteRow] = [:]
    var replies: [VisitReply.ID: ReplyRow] = [:]
    var favourites: [SocialProfile.ID: [Spot]] = [:]
    var removed: [RemovedLine] = []

    var usedPlaces: Set<SharedPlace.ID> {
        Set(plans.values.flatMap(\.options).map(\.spot.placeID)).union(notes.values.map(\.spot.placeID)).union(favourites.values.joined().map(\.placeID))
    }

    mutating func purge(before line: Date, linesBefore old: Date) {
        plans = plans.filter { $0.value.startsAt >= line }
        removed.removeAll { $0.at < old }
    }

    mutating func removeReplies(at moment: Date, where isGone: (VisitReply.ID, ReplyRow) -> Bool) {
        for (id, reply) in replies where isGone(id, reply) {
            replies[id] = nil
            let reader = reply.sender == reply.guest ? reply.author : reply.guest
            removed.append(.init(type: .reply, id: id.rawValue, author: reply.sender, reader: reader, at: moment))
        }
    }

    mutating func removeNotes(at moment: Date, where isGone: (LeftNote.ID, NoteRow) -> Bool) {
        for (id, note) in notes where isGone(id, note) {
            notes[id] = nil
            // A sealed note was read by nobody.
            if note.openedAt != nil { removed.append(.init(type: .note, id: id.rawValue, author: note.author, reader: note.reader, at: moment)) }
        }
    }

    /// Everything that lies between two people who are friends no longer.
    mutating func removeAll(between one: SocialProfile.ID, and other: SocialProfile.ID, at moment: Date) {
        let both: Set = [one, other]
        removeNotes(at: moment) { Set([$1.author, $1.reader]) == both }
        removeReplies(at: moment) { Set([$1.author, $1.guest]) == both }
        for (id, plan) in plans where both.contains(plan.owner) {
            plans[id]?.people.removeAll { $0.id != plan.owner && both.contains($0.id) }
        }
    }

    /// The account is gone, and everything of it.
    mutating func remove(_ id: SocialProfile.ID) {
        plans = plans.filter { $0.value.owner != id }
        for plan in plans.keys { plans[plan]?.people.removeAll { $0.id == id } }
        notes = notes.filter { $0.value.author != id && $0.value.reader != id }
        replies = replies.filter { $0.value.author != id && $0.value.guest != id }
        favourites[id] = nil
        removed.removeAll { $0.author == id || $0.reader == id }
    }
}

extension ScriptedSocial {
    // MARK: - For the owner, and for the sample

    /// As `private.suspend`: nobody sees this person or anything of theirs,
    /// and they can't write.
    public func suspend(_ id: SocialProfile.ID) {
        guard suspended.insert(id).inserted else { return }
        touchEverything(around: id)
    }

    public func unsuspend(_ id: SocialProfile.ID) {
        guard suspended.remove(id) != nil else { return }
        // Their friends read everything of theirs again, and they of their friends.
        for (pair, bond) in bonds where pair.has(id) && bond.status == .accepted { bonds[pair]?.acceptedAt = stamp() }
        touchEverything(around: id)
    }

    private func touchEverything(around id: SocialProfile.ID) {
        for visit in visits.values where visit.deletedAt == nil && shows(visit.id, reactionOf: id) { touch(visit.id) }
    }

    /// These people have been friends with each other all along.
    public func introduce(_ people: [SocialProfile.ID]) {
        for (index, one) in people.enumerated() {
            for other in people.dropFirst(index + 1) where bonds[Pair(one, other)] == nil {
                let since = now - 60 * 86_400
                bonds[Pair(one, other)] = Bond(requestedBy: one, status: .accepted, createdAt: since, acceptedAt: since)
            }
        }
    }

    /// Makes a note as old as the story it is in. Only a pretend server can.
    public func backdate(_ note: LeftNote.ID, to date: Date) { world.notes[note]?.createdAt = date }
    /// The same for a reply.
    public func backdate(_ reply: VisitReply.ID, to date: Date) { world.replies[reply]?.createdAt = date }

    // MARK: - Down

    func together(on device: String) async throws -> Together {
        try await begin(.together)
        let me = try user(on: device)
        let isReported = { (type: SocialReport.TargetType, id: String) in
            self.reports.contains { $0.reporter == me && $0.type == type && $0.target == id }
        }
        let plans = world.plans.compactMap { id, plan -> SharedPlan? in
            guard plan.startsAt > clock - SharedPlan.staysAfter, plan.people.contains(where: { $0.id == me && $0.leftAt == nil }),
                  canSee(plan.owner, viewer: me) else { return nil }
            return SharedPlan(
                id: id, ownerID: plan.owner, startsAt: plan.startsAt, status: plan.status, settledOptionID: plan.settled, updatedAt: plan.updatedAt,
                options: plan.options.compactMap { option in spot(option.spot).map { .init(id: option.id, spot: $0) } },
                people: plan.people.filter { $0.leftAt == nil && ($0.id == me || !isBlocked(me, $0.id)) }.compactMap { person in
                    card(person.id).map { card in
                        .init(
                            profile: card, answer: person.answer, votes: plan.options.map(\.id).filter(person.votes.contains), askedAt: person.askedAt,
                            answeredAt: person.answeredAt
                        )
                    }
                }
            )
        }
        let notes = world.notes.compactMap { id, note -> LeftNote? in
            // The reader hears of it after two hours, as the writer does of thanks.
            guard note.author == me || (note.reader == me && note.createdAt <= clock - LeftNote.toldAfter),
                  !isBlocked(note.author, note.reader), !isReported(.note, id.rawValue),
                  let author = card(note.author), let reader = card(note.reader), let spot = spot(note.spot) else { return nil }
            return LeftNote(
                id: id, author: author, reader: reader, spot: spot, text: note.author == me || note.openedAt != nil ? note.text : nil,
                createdAt: note.createdAt, openedAt: note.reader == me ? note.openedAt : nil,
                thankedAt: note.thankedAt.flatMap { note.reader == me || $0 <= clock - LeftNote.toldAfter ? $0 : nil }
            )
        }
        let replies = world.replies.compactMap { id, reply -> VisitReply? in
            guard sees(reply, me), !isReported(.reply, id.rawValue) else { return nil }
            return VisitReply(id: id, visitID: reply.visit, guestID: reply.guest, senderID: reply.sender, text: reply.text, createdAt: reply.createdAt)
        }
        let favourites = world.favourites.filter { canSee($0.key, viewer: me) }.flatMap { user, spots in
            spots.enumerated().compactMap { position, row in spot(row).map { Favourite(userID: user, position: position, spot: $0) } }
        }
        // To the one who blocked, and to nobody else.
        let withBlocked = plans.map(\.id).filter { id in
            world.plans[id]?.people.contains { $0.leftAt == nil && blocks[Block(blocker: me, blocked: $0.id)] != nil } == true
        }
        return Together(
            plans: plans.sorted { ($0.startsAt, $0.id.rawValue) < ($1.startsAt, $1.id.rawValue) },
            notes: notes.sorted { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) },
            replies: replies.sorted { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) },
            favourites: favourites.sorted { ($0.userID.rawValue, $0.position) < ($1.userID.rawValue, $1.position) },
            plansWithBlocked: Set(withBlocked), serverTime: clock
        )
    }

    /// The two of them only, and the guest only while the visit is theirs to read.
    func sees(_ reply: TogetherWorld.ReplyRow, _ me: SocialProfile.ID) -> Bool {
        guard let visit = visits[reply.visit], visit.deletedAt == nil, !isBlocked(reply.author, reply.guest) else { return false }
        return reply.author == me || (reply.guest == me && readable(visit, by: me))
    }

    private func spot(_ row: TogetherWorld.Spot) -> TogetherPlace? {
        places.first { $0.id == row.placeID }.map {
            TogetherPlace(place: SharedPlace(id: $0.id, reference: $0.reference), label: row.label, photoSpot: row.coordinate)
        }
    }

    // MARK: - Up

    func send(_ change: TogetherChange, on device: String) async throws {
        try await begin(change.call)
        let me = try member(on: device)
        guard change.identifiers.allSatisfy(SocialPaths.isLowercaseUUID) else { throw SocialError.refused }
        switch change {
        case .savePlan(let draft): try save(draft, by: me)
        case .answerPlan(let id, let answer, let votes): try self.answer(id, answer, votes, by: me)
        case .settlePlan(let id, let option): try settle(id, option, by: me)
        case .cancelPlan(let id): cancel(id, by: me)
        case .leavePlan(let id): try leave(id, by: me)
        case .leaveNote(let draft): try leave(draft, by: me)
        case .openNote(let id): _ = try open(id, by: me)
        case .thankNote(let id): try thank(id, by: me)
        case .removeNote(let id): world.removeNotes(at: clock) { $0 == id && ($1.author == me || $1.reader == me) }
        case .sendReply(let draft): try reply(draft, by: me)
        case .removeReply(let id): world.removeReplies(at: clock) { $0 == id && $1.sender == me }
        case .setFavourites(let spots): try setFavourites(spots, by: me)
        }
        try finish()
    }

    func openNote(_ id: LeftNote.ID, on device: String) async throws -> String {
        try await begin(.openNote)
        let text = try open(id, by: try member(on: device))
        try finish()
        return text
    }

    private func isFriend(_ id: SocialProfile.ID, of me: SocialProfile.ID) -> Bool { id != me && canSee(id, viewer: me) }

    /// The place through `upsert_place`, as the phone asks for it, and what
    /// goes beside it. A label and a spot are dropped anywhere but at an Apple place.
    private func stored(_ spot: TogetherPlace, by me: SocialProfile.ID) throws -> TogetherWorld.Spot {
        let place = try place(for: spot.place.reference.asSent, by: me)
        guard place.reference.provider == .apple else { return .init(placeID: place.id) }
        guard (spot.latitude == nil) == (spot.longitude == nil) else { throw SocialError.refused }
        let label = (spot.placeLabel ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard label.unicodeScalars.count <= VisitUpload.labelLimit, !Self.hasBannedWord(label, .text) else { throw SocialError.refused }
        return .init(
            placeID: place.id, label: label.isEmpty ? nil : label,
            coordinate: spot.latitude.flatMap { latitude in spot.longitude.map { Coordinate(latitude: latitude, longitude: $0) } }
        )
    }

    private func line(_ text: String, upTo limit: Int) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...limit).contains(text.unicodeScalars.count), !Self.hasBannedWord(text, .text) else { throw SocialError.refused }
        return text
    }

    private func save(_ draft: PlanDraft, by me: SocialProfile.ID) throws {
        // The places first, each in a call of its own, as the phone does it.
        let options = try draft.options.map { TogetherWorld.PlanRow.Option(id: $0.id, spot: try stored($0.spot, by: me)) }
        guard (1...SharedPlan.mostPlaces).contains(options.count), Set(options.map(\.id)).count == options.count else { throw SocialError.refused }
        let asked = Set(draft.people).subtracting([me])
        guard (1...SharedPlan.mostFriends).contains(asked.count) else { throw SocialError.refused }
        let taken = world.plans.filter { $0.key != draft.id }.values.flatMap(\.options).map(\.id)
        guard Set(taken).isDisjoint(with: options.map(\.id)) else { throw SocialError.refused }

        let existing = world.plans[draft.id]
        if let existing {
            guard existing.owner == me else { throw SocialError.refused }
            let isSame = Self.isSameTime(existing.startsAt, draft.startsAt) && existing.options.map(\.id) == options.map(\.id)
            guard existing.status == .open else {
                // The same plan again, after its answer was lost, is no change.
                if isSame { return }
                throw SocialError.refused
            }
            if isSame, existing.startsAt <= clock { return }
        }
        guard draft.startsAt > clock, draft.startsAt <= clock + SharedPlan.furthestAhead else { throw SocialError.refused }
        let friends = draft.people.filter { isFriend($0, of: me) }
        guard !friends.isEmpty else { throw SocialError.notFound }
        if existing == nil { try spend(.plans, by: me) }

        let moment = stamp()
        var plan = existing ?? .init(owner: me, startsAt: draft.startsAt, updatedAt: moment, people: [.init(id: me, answer: .in, askedAt: moment, answeredAt: moment)])
        let isMoved = !Self.isSameTime(plan.startsAt, draft.startsAt)
        if isMoved { try spend(.planNotices, by: me) }
        if friends.contains(where: { id in !plan.people.contains { $0.id == id } }) { try spend(.planNotices, by: me) }
        if isMoved || plan.options.map(\.id) != options.map(\.id) || plan.options.map(\.spot) != options.map(\.spot) { plan.updatedAt = moment }
        plan.startsAt = draft.startsAt
        plan.options = options
        plan.people.removeAll { $0.id != me && $0.leftAt == nil && !friends.contains($0.id) }
        for index in plan.people.indices {
            plan.people[index].votes.formIntersection(options.map(\.id))
            if isMoved, plan.people[index].id != me {
                plan.people[index].answer = nil
                plan.people[index].answeredAt = nil
                plan.people[index].votes = []
                plan.people[index].askedAt = moment
            }
        }
        for id in friends where !plan.people.contains(where: { $0.id == id }) { plan.people.append(.init(id: id, askedAt: moment)) }
        world.plans[draft.id] = plan
    }

    /// The phone's times have milliseconds.
    private static func isSameTime(_ one: Date, _ other: Date) -> Bool { abs(one.timeIntervalSince(other)) < 0.001 }

    /// The plan and where this person is in it, if they are.
    private func part(_ id: SharedPlan.ID, of me: SocialProfile.ID) throws -> (plan: TogetherWorld.PlanRow, index: Int) {
        guard let plan = world.plans[id], let index = plan.people.firstIndex(where: { $0.id == me && $0.leftAt == nil }),
              canSee(plan.owner, viewer: me) else { throw SocialError.notFound }
        return (plan, index)
    }

    private func answer(_ id: SharedPlan.ID, _ answer: SharedPlan.Answer, _ votes: [SharedPlan.Option.ID], by me: SocialProfile.ID) throws {
        var (plan, index) = try part(id, of: me)
        guard plan.status != .cancelled, plan.startsAt > clock, plan.owner != me || answer == .in else { throw SocialError.refused }
        if plan.people[index].answer != answer {
            try spend(.planNotices, by: me)
            plan.people[index].answeredAt = stamp()
        }
        plan.people[index].answer = answer
        if plan.status == .open { plan.people[index].votes = answer == .in ? Set(votes).intersection(plan.options.map(\.id)) : [] }
        world.plans[id] = plan
    }

    private func settle(_ id: SharedPlan.ID, _ option: SharedPlan.Option.ID, by me: SocialProfile.ID) throws {
        var plan = try part(id, of: me).plan
        guard plan.owner == me else { throw SocialError.refused }
        if plan.status == .settled, plan.settled == option { return }
        guard plan.status == .open, plan.options.contains(where: { $0.id == option }) else { throw SocialError.refused }
        plan.status = .settled
        plan.settled = option
        plan.updatedAt = stamp()
        world.plans[id] = plan
    }

    private func cancel(_ id: SharedPlan.ID, by me: SocialProfile.ID) {
        guard var plan = world.plans[id], plan.owner == me, plan.status != .cancelled else { return }
        plan.status = .cancelled
        plan.settled = nil
        plan.options = []
        for index in plan.people.indices { plan.people[index].votes = [] }
        plan.updatedAt = stamp()
        world.plans[id] = plan
    }

    private func leave(_ id: SharedPlan.ID, by me: SocialProfile.ID) throws {
        guard let plan = world.plans[id], let index = plan.people.firstIndex(where: { $0.id == me && $0.leftAt == nil }) else { return }
        // Whoever made it calls it off instead.
        guard plan.owner != me else { throw SocialError.refused }
        world.plans[id]?.people[index].leftAt = stamp()
        world.plans[id]?.people[index].votes = []
    }

    private func leave(_ draft: NoteDraft, by me: SocialProfile.ID) throws {
        let spot = try stored(draft.spot, by: me)
        if let known = world.notes[draft.id] {
            guard known.author == me else { throw SocialError.refused }
            return
        }
        let text = try line(draft.text, upTo: LeftNote.textLimit)
        guard isFriend(draft.readerID, of: me) else { throw SocialError.notFound }
        try spend(.notes, by: me)
        world.notes[draft.id] = .init(author: me, reader: draft.readerID, spot: spot, text: text, createdAt: stamp())
    }

    private func open(_ id: LeftNote.ID, by me: SocialProfile.ID) throws -> String {
        guard let note = world.notes[id], note.reader == me, !isBlocked(me, note.author) else { throw SocialError.notFound }
        if note.openedAt == nil { world.notes[id]?.openedAt = stamp() }
        return note.text
    }

    private func thank(_ id: LeftNote.ID, by me: SocialProfile.ID) throws {
        guard let note = world.notes[id], note.reader == me, !isBlocked(me, note.author) else { throw SocialError.notFound }
        guard note.openedAt != nil else { throw SocialError.refused }
        if note.thankedAt == nil { world.notes[id]?.thankedAt = stamp() }
    }

    private func reply(_ draft: ReplyDraft, by me: SocialProfile.ID) throws {
        if let known = world.replies[draft.id] {
            guard known.sender == me else { throw SocialError.refused }
            return
        }
        let text = try line(draft.text, upTo: VisitReply.textLimit)
        guard let visit = visits[draft.visitID], visit.deletedAt == nil, draft.guestID != visit.userID, me == visit.userID || me == draft.guestID,
              canSee(visit.userID, viewer: draft.guestID), readable(visit, by: draft.guestID) else { throw SocialError.notFound }
        try spend(.replies, by: me)
        world.replies[draft.id] = .init(
            visit: visit.id, author: visit.userID, guest: draft.guestID, sender: me, text: text, createdAt: stamp()
        )
    }

    private func setFavourites(_ spots: [TogetherPlace], by me: SocialProfile.ID) throws {
        guard spots.count <= Favourite.most else { throw SocialError.refused }
        var kept: [TogetherWorld.Spot] = []
        for spot in try spots.map({ try stored($0, by: me) }) where !kept.contains(where: { $0.placeID == spot.placeID }) { kept.append(spot) }
        world.favourites[me] = kept
    }
}

private extension TogetherChange {
    var call: ScriptedSocial.Call {
        switch self {
        case .savePlan: .savePlan
        case .answerPlan: .answerPlan
        case .settlePlan: .settlePlan
        case .cancelPlan: .cancelPlan
        case .leavePlan: .leavePlan
        case .leaveNote: .leaveNote
        case .openNote: .openNote
        case .thankNote: .thankNote
        case .removeNote: .removeNote
        case .sendReply: .sendReply
        case .removeReply: .removeReply
        case .setFavourites: .setFavourites
        }
    }

    /// Every identifier this phone made up.
    var identifiers: [String] {
        switch self {
        case .savePlan(let draft): [draft.id.rawValue] + draft.options.map(\.id.rawValue)
        case .setFavourites: []
        default: [subject]
        }
    }
}
