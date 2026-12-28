import Foundation

// What the screens read about plans, notes, replies and favourites. The people
// and places are already looked up, and what the user did and hasn't been sent
// yet is in here as if it had been.

/// A plan as its page and its row show it.
public struct PlanItem: Identifiable, Hashable, Sendable {
    public struct Option: Identifiable, Hashable, Sendable {
        public var id: SharedPlan.Option.ID
        public var spot: TogetherPlace
        /// Who would like this one. Blocked and hidden people are left out, as everywhere.
        public var voters: [SocialProfile]
        public var isVotedByMe: Bool

        public var voteCount: Int { voters.count }
    }

    /// What somebody on the plan wrote to everybody on it.
    public struct Line: Identifiable, Hashable, Sendable {
        public var id: PlanLine.ID
        /// `nil` for somebody who has left the plan and isn't a friend.
        public var author: SocialProfile?
        public var text: String
        public var isMine: Bool
        public var at: Date
        public var isWaiting: Bool
        /// The server wouldn't take it. Only the user has it, until
        /// `SocialSync.retryLine` or `.removePlanLine`.
        public var isNotSent = false
    }

    public var id: SharedPlan.ID
    public var owner: SocialProfile
    public var isMine: Bool
    public var startsAt: Date
    public var status: SharedPlan.Status
    /// In the maker's order.
    public var options: [Option]
    /// The place it was settled on.
    public var settled: Option?
    /// The maker first, then who is in, who hasn't said, who can't.
    public var people: [SharedPlan.Person]
    /// `nil` until the user says. The maker is in.
    public var myAnswer: SharedPlan.Answer?
    /// It is still ahead, and the user hasn't said.
    public var needsAnswer: Bool
    /// Its time has passed. It is gone a day after.
    public var isPast: Bool
    /// Something about it is still on its way to the server.
    public var isWaiting: Bool
    /// People in it whom the user hid: they are in none of the lists here.
    /// Whoever changes the plan has to ask them again (`PlanDraft.people`), or
    /// they are out of it.
    public var hiddenIDs: [SocialProfile.ID] = []
    /// How many of those are coming.
    public var hiddenGoingCount = 0
    /// Somebody the user blocked is in it too, in a plan someone else made.
    /// That person isn't told, and is in none of the lists here.
    public var hasBlockedPerson = false
    /// Oldest first. Not those of anybody blocked, hidden or reported.
    public var lines: [Line] = []
    /// It had another time or other places when the user was first asked.
    public var wasMoved = false

    /// Its maker can still change it, a settled one too: with another time or
    /// other places it is open again and everybody is asked anew.
    public var canChange: Bool { isMine && status != .cancelled && !isPast }
    /// Whether the server still takes a line on it.
    public func takesLines(at now: Date) -> Bool { now < startsAt + SharedPlan.staysAfter }
    public var hiddenCount: Int { hiddenIDs.count }
    /// Everyone who said they are coming, the maker included.
    public var going: [SocialProfile] { people.filter { $0.answer == .in }.map(\.profile) }
    /// The place with the most votes, the earlier one when it is a draw. `nil` before anyone voted.
    public var leading: Option? {
        options.enumerated().filter { $0.element.voteCount > 0 }.max { ($0.element.voteCount, -$0.offset) < ($1.element.voteCount, -$1.offset) }?.element
    }
}

/// A note, seen from either side.
public struct NoteItem: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        /// For the reader: not been there yet. For the writer: not thanked,
        /// which is all the writer can know.
        case sealed
        /// The reader has been there, and the words are on their way.
        case opening
        case opened
        /// The reader said thanks.
        case thanked
    }

    public var id: LeftNote.ID
    /// The other one: who wrote it, or for the user's own whom it is for.
    public var person: SocialProfile
    public var isMine: Bool
    public var spot: TogetherPlace
    /// `nil` while sealed for the user.
    public var text: String?
    public var leftAt: Date
    public var state: State
    public var isWaiting: Bool
}

public struct NoteBox: Hashable, Sendable {
    /// Sealed ones, newest first.
    public var sealed: [NoteItem] = []
    /// Those the user opened, newest first.
    public var opened: [NoteItem] = []
    /// Those the user left, newest first.
    public var left: [NoteItem] = []

    public init(sealed: [NoteItem] = [], opened: [NoteItem] = [], left: [NoteItem] = []) {
        self.sealed = sealed
        self.opened = opened
        self.left = left
    }
}

/// The lines about one visit between the user and one other person.
public struct ReplyThread: Identifiable, Hashable, Sendable {
    public struct Line: Identifiable, Hashable, Sendable {
        public var id: VisitReply.ID
        public var text: String
        public var isMine: Bool
        public var at: Date
        /// The other one's, and not looked at yet.
        public var isNew: Bool
        public var isWaiting: Bool
        /// The server wouldn't take it. Only the user has it, until
        /// `SocialSync.retryReply` or `.removeReply`.
        public var isNotSent = false
    }

    public var visitID: SharedVisit.ID
    /// The other person, whoever of the two made the visit.
    public var person: SocialProfile
    /// The one of the two who isn't the visit's author.
    public var guestID: SocialProfile.ID
    /// Oldest first.
    public var lines: [Line]

    public var id: String { "\(visitID.rawValue).\(person.id.rawValue)" }
    public var unreadCount: Int { lines.count(where: \.isNew) }
}

/// A place the user wants to go to and friends said they want to go to as well.
public struct SharedWant: Identifiable, Hashable, Sendable {
    public var place: Place
    /// By name.
    public var friends: [SocialProfile]

    public var id: Place.ID { place.id }
}
