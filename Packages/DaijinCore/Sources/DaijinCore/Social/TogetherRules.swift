import Foundation

// What follows from plans, notes, replies and favourites without asking
// anyone: which places are the same, how a change looks before the server has
// it, and which notes a visit opens.

extension TogetherPlace {
    /// The same place for two people: the same listing, or the same name
    /// within a few steps, which is all a place somebody added has.
    public func isSame(as other: TogetherPlace) -> Bool {
        if place.reference.isSameListing(as: other.place.reference) { return true }
        return isNear(name: other.name, coordinate: other.coordinate)
    }

    /// Whether this is one of the journal's places. The journal's own name
    /// and spot are compared here, on the phone.
    public func isSame(as other: Place) -> Bool {
        if place.reference.isSameListing(as: PlaceReference(other)) { return true }
        return isNear(name: other.name, coordinate: other.coordinate)
    }

    private func isNear(name other: String?, coordinate spot: Coordinate?) -> Bool {
        guard let name, let other, let coordinate, let spot else { return false }
        let key = SocialPaths.nameKey(name)
        return !key.isEmpty && key == SocialPaths.nameKey(other) && coordinate.distance(to: spot) <= SocialStore.samePlaceDistance
    }

    /// As the user may tell it to others. At an Apple place the name and the
    /// spot beside it belong to whoever took a photo there: a friend's stay
    /// with the friend, and the user's own go instead, if there are any.
    ///
    /// - Parameter own: The user's places, from the journal: `OwnPlace.all`.
    public func told(with own: [OwnPlace]) -> TogetherPlace {
        guard applePlaceID != nil else { return self }
        let mine = own.first { place.reference.isSameListing(as: PlaceReference($0.place)) }
        return TogetherPlace(place: place, photoSpot: mine?.photoSpot)
    }

    public var city: City? {
        place.reference.city.flatMap(City.init(rawValue:)) ?? coordinate.flatMap(City.containing)
    }
}

extension TogetherChange {
    /// The plan, note or reply it is about. One change of favourites replaces another.
    var subject: String {
        switch self {
        case .savePlan(let draft): draft.id.rawValue
        case .answerPlan(let id, _, _), .settlePlan(let id, _), .cancelPlan(let id), .leavePlan(let id): id.rawValue
        case .sayInPlan(let draft): draft.id.rawValue
        case .removePlanLine(let id): id.rawValue
        case .leaveNote(let draft): draft.id.rawValue
        case .openNote(let id), .thankNote(let id), .removeNote(let id): id.rawValue
        case .sendReply(let draft): draft.id.rawValue
        case .removeReply(let id): id.rawValue
        case .setFavourites: "favourites"
        }
    }

    /// What a day's limit on the server counts together.
    var limited: String {
        switch self {
        case .savePlan: "plan"
        case .answerPlan: "answer"
        case .sayInPlan: "line"
        case .leaveNote: "note"
        case .sendReply: "reply"
        case .setFavourites: "favourites"
        case .settlePlan, .cancelPlan, .leavePlan, .removePlanLine, .openNote, .thankNote, .removeNote, .removeReply: subject
        }
    }

    /// Takes something away from others. Sent also while signing out.
    var isRemoval: Bool {
        switch self {
        case .cancelPlan, .leavePlan, .removePlanLine, .removeNote, .removeReply: true
        default: false
        }
    }

    /// Makes the thing it is about, so taking that away before it was sent leaves nothing to send.
    var isMaking: Bool {
        switch self {
        case .savePlan, .sayInPlan, .leaveNote, .sendReply: true
        default: false
        }
    }

    /// The plan a line is for. It can't go before that.
    var plan: String? {
        if case .sayInPlan(let draft) = self { draft.planID.rawValue } else { nil }
    }

    /// The user's own words to somebody. Refused, they are kept as not sent,
    /// so that nothing the user wrote is lost.
    var keepsWords: Bool {
        switch self {
        case .sendReply, .sayInPlan: true
        default: false
        }
    }

    /// A later one of the same kind says all of it again.
    func isReplaced(by later: TogetherChange) -> Bool {
        guard subject == later.subject else { return false }
        return switch (self, later) {
        case (.savePlan, .savePlan), (.answerPlan, .answerPlan), (.setFavourites, .setFavourites): true
        default: false
        }
    }
}

extension Together {
    /// As it will be once the server has taken `change`. Doing it twice, or on
    /// top of an answer that has it already, changes nothing more.
    ///
    /// - Parameter known: Everyone this phone has a card of, `me` included.
    func applying(_ change: TogetherChange, by me: SocialProfile, at date: Date, known: [SocialProfile.ID: SocialProfile]) -> Together {
        var result = self
        switch change {
        case .savePlan(let draft):
            result.save(draft, by: me, at: date, known: known)
        case .answerPlan(let id, let answer, let votes):
            result.change(id) { plan in
                guard plan.status != .cancelled, let index = plan.people.firstIndex(where: { $0.id == me.id }) else { return }
                if plan.people[index].answer != answer || plan.people[index].answeredAt == nil { plan.people[index].answeredAt = date }
                plan.people[index].answer = answer
                if plan.status == .open {
                    let options = Set(plan.options.map(\.id))
                    plan.people[index].votes = answer == .in ? votes.filter(options.contains) : []
                }
            }
        case .settlePlan(let id, let option):
            result.change(id) { plan in
                guard plan.status == .open, plan.ownerID == me.id, plan.options.contains(where: { $0.id == option }) else { return }
                plan.status = .settled
                plan.settledOptionID = option
                plan.updatedAt = date
            }
        case .cancelPlan(let id):
            result.change(id) { plan in
                guard plan.status != .cancelled, plan.ownerID == me.id else { return }
                plan.status = .cancelled
                plan.settledOptionID = nil
                plan.options = []
                for index in plan.people.indices { plan.people[index].votes = [] }
                plan.updatedAt = date
            }
        case .leavePlan(let id):
            result.plans.removeAll { $0.id == id && $0.ownerID != me.id }
        case .sayInPlan(let draft):
            result.change(draft.planID) { plan in
                guard !plan.lines.contains(where: { $0.id == draft.id }) else { return }
                plan.lines.append(PlanLine(id: draft.id, authorID: me.id, text: draft.text, at: date))
            }
        case .removePlanLine(let id):
            for index in plans.indices { result.plans[index].lines.removeAll { $0.id == id && $0.authorID == me.id } }
        case .leaveNote(let draft):
            guard !notes.contains(where: { $0.id == draft.id }), let reader = known[draft.readerID] else { break }
            result.notes.append(LeftNote(id: draft.id, author: me, reader: reader, spot: draft.spot, text: draft.text, createdAt: date))
        case .openNote(let id):
            guard let index = notes.firstIndex(where: { $0.id == id && $0.reader.id == me.id }), notes[index].openedAt == nil else { break }
            result.notes[index].openedAt = date
        case .thankNote(let id):
            guard let index = notes.firstIndex(where: { $0.id == id && $0.reader.id == me.id }), notes[index].thankedAt == nil else { break }
            result.notes[index].thankedAt = date
        case .removeNote(let id):
            result.notes.removeAll { $0.id == id }
        case .sendReply(let draft):
            guard !replies.contains(where: { $0.id == draft.id }) else { break }
            result.replies.append(VisitReply(
                id: draft.id, visitID: draft.visitID, guestID: draft.guestID, senderID: me.id, text: draft.text, createdAt: date
            ))
        case .removeReply(let id):
            result.replies.removeAll { $0.id == id && $0.senderID == me.id }
        case .setFavourites(let spots):
            result.favourites.removeAll { $0.userID == me.id }
            result.favourites += spots.prefix(Favourite.most).enumerated().map { Favourite(userID: me.id, position: $0.offset, spot: $0.element) }
        }
        return result
    }

    private mutating func change(_ id: SharedPlan.ID, _ work: (inout SharedPlan) -> Void) {
        guard let index = plans.firstIndex(where: { $0.id == id }) else { return }
        work(&plans[index])
    }

    private mutating func save(_ draft: PlanDraft, by me: SocialProfile, at date: Date, known: [SocialProfile.ID: SocialProfile]) {
        var asked: [SocialProfile.ID] = []
        for id in draft.people where id != me.id && !asked.contains(id) { asked.append(id) }
        guard let index = plans.firstIndex(where: { $0.id == draft.id }) else {
            plans.append(SharedPlan(
                id: draft.id, ownerID: me.id, startsAt: draft.startsAt, updatedAt: date, options: draft.options,
                people: [.init(profile: me, answer: .in, askedAt: date, answeredAt: date)]
                    + asked.compactMap { known[$0] }.map { .init(profile: $0, askedAt: date) }
            ))
            return
        }
        var plan = plans[index]
        guard plan.status != .cancelled, plan.ownerID == me.id else { return }
        let isMoved = abs(plan.startsAt.timeIntervalSince(draft.startsAt)) >= 0.001
        let isNewPlace = draft.options.contains { new in !plan.options.contains { $0.spot.isSame(as: new.spot) } }
        // By the places and not by what is said of them, which the server cleans.
        let isSame = !isMoved && plan.options.map(\.id) == draft.options.map(\.id) && !isNewPlace
        // Only other people on it: a settled plan stays settled.
        if plan.status == .settled, isSame {
            plan.people.removeAll { $0.id != me.id && !asked.contains($0.id) }
            plan.ask(asked, at: date, known: known)
            plans[index] = plan
            return
        }
        // Another time or another place is another question, and so is any
        // change to a plan that was settled.
        let asksAgain = isMoved || isNewPlace || plan.status == .settled
        plan.status = .open
        plan.settledOptionID = nil
        let options = Set(draft.options.map(\.id))
        plan.people.removeAll { $0.id != me.id && !asked.contains($0.id) }
        for position in plan.people.indices {
            plan.people[position].votes.removeAll { !options.contains($0) }
            if asksAgain, plan.people[position].id != me.id {
                plan.people[position].votes = []
                plan.people[position].askedAt = date
                plan.people[position].answer = nil
                plan.people[position].answeredAt = nil
            }
        }
        plan.ask(asked, at: date, known: known)
        if asksAgain || plan.options != draft.options { plan.updatedAt = date }
        plan.startsAt = draft.startsAt
        plan.options = draft.options
        plans[index] = plan
    }

    /// What is left for `me` with these friends. When a friendship ends,
    /// everything between the two goes with it, before the server says so.
    ///
    /// - Parameter authors: Who made each visit this phone holds.
    func limited(
        to friends: Set<SocialProfile.ID>, of me: SocialProfile.ID, blocked: Set<SocialProfile.ID>, authors: [SharedVisit.ID: SocialProfile.ID]
    ) -> Together {
        var result = self
        result.plans = plans.filter { $0.ownerID == me || friends.contains($0.ownerID) }.map { plan in
            var plan = plan
            // In a friend's plan people who aren't friends still see each other.
            let isMine = plan.ownerID == me
            let isGone = { (id: SocialProfile.ID) in id != me && (blocked.contains(id) || (isMine && !friends.contains(id))) }
            plan.people.removeAll { isGone($0.id) }
            // Somebody who left the plan still said what they said.
            plan.lines.removeAll { isGone($0.authorID) }
            return plan
        }
        result.notes = notes.filter { friends.contains($0.author.id == me ? $0.reader.id : $0.author.id) }
        result.replies = replies.filter { reply in
            guard let other = reply.other(than: me, authors: authors) else { return false }
            return friends.contains(other)
        }
        result.favourites = favourites.filter { $0.userID == me || friends.contains($0.userID) }
        return result
    }
}

private extension SharedPlan {
    /// Puts those on the plan who aren't on it.
    mutating func ask(_ ids: [SocialProfile.ID], at date: Date, known: [SocialProfile.ID: SocialProfile]) {
        for id in ids where !people.contains(where: { $0.id == id }) {
            if let profile = known[id] { people.append(.init(profile: profile, askedAt: date)) }
        }
    }
}

extension VisitReply {
    /// The one of the two who isn't `me`. `nil` when this phone can't tell.
    func other(than me: SocialProfile.ID, authors: [SharedVisit.ID: SocialProfile.ID]) -> SocialProfile.ID? {
        if guestID != me { return guestID }
        return senderID != me ? senderID : authors[visitID]
    }
}

/// Which sealed notes a visit opens. One function, so the sync, the screens and
/// the tests can't disagree.
///
/// Who sees the visit makes no difference: the writer is never told, so an
/// "Only me" visit opens a note as well.
public enum NoteOpening {
    /// Whether `visit` means that the reader has been there since the note was
    /// left: a photo taken at that place, on a visit begun afterwards.
    public static func opens(_ spot: TogetherPlace, leftAt: Date, with visit: Visit, at place: Place?) -> Bool {
        guard !visit.isDeleted, visit.moment != nil, let place, visit.placeID == place.id, visit.startedAt > leftAt else { return false }
        return spot.isSame(as: place)
    }

    /// The sealed notes among `notes` that these visits open.
    public static func opened(_ notes: [NoteItem], by visits: [Visit], at places: [Place]) -> [LeftNote.ID] {
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return notes.filter { note in
            !note.isMine && note.state == .sealed
                && visits.contains { opens(note.spot, leftAt: note.leftAt, with: $0, at: $0.placeID.flatMap { byID[$0] }) }
        }.map(\.id)
    }
}
