import Foundation

// Plans, notes left at a place, replies and favourites, exactly as `together()`
// sends them and as the outbox sends changes to them. Like the rest of the wire
// nothing here has a field for what anything cost, a card, a bank's text or
// where anyone is now, and a test reads the encoded keys to keep it that way.

/// A place as it is told inside a plan, a note or a favourite: the server's
/// row, and at an Apple place what is the teller's own, the name they typed and
/// where their photo was taken.
public struct TogetherPlace: Hashable, Codable, Sendable {
    public var place: SharedPlace
    public var placeLabel: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(place: SharedPlace, label: String? = nil, photoSpot: Coordinate? = nil) {
        self.place = place
        // Anywhere else the place says both itself.
        let isApple = place.reference.provider == .apple
        placeLabel = isApple ? label : nil
        latitude = isApple ? photoSpot?.latitude : nil
        longitude = isApple ? photoSpot?.longitude : nil
    }

    /// One of the user's own places, or a starter place. The server's identifier
    /// for it comes back with the next read.
    ///
    /// - Parameter photoSpot: At an Apple place, where the user's own photo was
    ///   taken. Never the journal's coordinate, which may be Apple's.
    public init(_ place: Place, photoSpot: Coordinate? = nil) {
        var reference = PlaceReference(place)
        if reference.provider == .seed {
            // The catalogue's own words, for the screen. Only the identifier is sent.
            reference = PlaceReference(
                provider: .seed, providerPlaceID: reference.providerPlaceID, name: place.name, coordinate: place.coordinate,
                city: place.city?.rawValue, category: place.category.rawValue
            )
        }
        self.init(place: SharedPlace(id: .init("local.\(place.id.rawValue)"), reference: reference), photoSpot: photoSpot)
    }

    public init(_ place: FriendPlace) {
        self.init(place: place.place, label: place.label, photoSpot: place.photoCoordinate)
    }

    public init(_ item: FeedItem) {
        self.init(place: item.place, label: item.visit.placeLabel, photoSpot: item.visit.coordinate)
    }

    /// The catalogue's name, the maker's own, or for an Apple place the name
    /// they typed. `nil` for an Apple place without one: look `applePlaceID` up.
    public var name: String? { place.reference.name ?? placeLabel }
    /// See `FeedItem.applePlaceID`.
    public var applePlaceID: String? { place.reference.provider == .apple ? place.reference.providerPlaceID : nil }
    /// Where the place is; for an Apple place, where a photo was taken there.
    public var coordinate: Coordinate? {
        place.reference.coordinate ?? latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } }
    }

    private enum CodingKeys: String, CodingKey {
        case place
        case placeLabel = "place_label"
        case latitude = "lat"
        case longitude = "lng"
    }
}

/// A plan to eat together: one time, one to three places, and the people asked.
/// It says where people mean to go. Being in one is not a visit.
public struct SharedPlan: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<SharedPlan>

    public static let mostPlaces = 3
    /// Friends asked, the maker not counted.
    public static let mostFriends = 11
    /// The server takes a time up to this far ahead.
    public static let furthestAhead: TimeInterval = 90 * 86_400
    /// How long after its time a plan is still there.
    public static let staysAfter: TimeInterval = 86_400

    public enum Status: String, Codable, Sendable {
        case open
        /// The maker picked the place.
        case settled
        /// Called off. Its places are gone, and it says only that.
        case cancelled
    }

    public enum Answer: String, Codable, Sendable {
        case `in`
        case out
    }

    public struct Option: Identifiable, Hashable, Codable, Sendable {
        public typealias ID = RecordID<Option>

        public let id: ID
        public var spot: TogetherPlace

        public init(id: ID = .init(SocialPaths.newID()), spot: TogetherPlace) {
            self.id = id
            self.spot = spot
        }

        private enum CodingKeys: String, CodingKey { case id }

        /// One flat object, as the server sends it.
        public init(from decoder: any Decoder) throws {
            id = try decoder.container(keyedBy: CodingKeys.self).decode(ID.self, forKey: .id)
            spot = try TogetherPlace(from: decoder)
        }

        public func encode(to encoder: any Encoder) throws {
            try spot.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
        }
    }

    public struct Person: Identifiable, Hashable, Codable, Sendable {
        public var profile: SocialProfile
        /// `nil` until they say.
        public var answer: Answer?
        /// The places they would like, as many as they want.
        public var votes: [Option.ID]
        public var askedAt: Date
        public var answeredAt: Date?

        public var id: SocialProfile.ID { profile.id }

        public init(profile: SocialProfile, answer: Answer? = nil, votes: [Option.ID] = [], askedAt: Date, answeredAt: Date? = nil) {
            self.profile = profile
            self.answer = answer
            self.votes = votes
            self.askedAt = askedAt
            self.answeredAt = answeredAt
        }

        private enum CodingKeys: String, CodingKey {
            case profile, answer, votes
            case askedAt = "asked_at"
            case answeredAt = "answered_at"
        }
    }

    public let id: ID
    public var ownerID: SocialProfile.ID
    public var startsAt: Date
    public var status: Status
    public var settledOptionID: Option.ID?
    /// When the maker last changed, settled or called it off. An answer doesn't move it.
    public var updatedAt: Date
    public var options: [Option]
    /// The maker is one of them.
    public var people: [Person]
    /// What people on it wrote, oldest first.
    public var lines: [PlanLine]

    public init(
        id: ID, ownerID: SocialProfile.ID, startsAt: Date, status: Status = .open, settledOptionID: Option.ID? = nil, updatedAt: Date,
        options: [Option], people: [Person], lines: [PlanLine] = []
    ) {
        self.id = id
        self.ownerID = ownerID
        self.startsAt = startsAt
        self.status = status
        self.settledOptionID = settledOptionID
        self.updatedAt = updatedAt
        self.options = options
        self.people = people
        self.lines = lines
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case startsAt = "starts_at"
        case status
        case settledOptionID = "settled_option_id"
        case updatedAt = "updated_at"
        case options, people, lines
    }

    /// An answer from before there were lines has none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ID.self, forKey: .id)
        ownerID = try container.decode(SocialProfile.ID.self, forKey: .ownerID)
        startsAt = try container.decode(Date.self, forKey: .startsAt)
        status = try container.decode(Status.self, forKey: .status)
        settledOptionID = try container.decodeIfPresent(Option.ID.self, forKey: .settledOptionID)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        options = try container.decode([Option].self, forKey: .options)
        people = try container.decode([Person].self, forKey: .people)
        lines = try container.decodeIfPresent([PlanLine].self, forKey: .lines) ?? []
    }
}

/// A short line to everybody on a plan, such as "Running late". It goes with the plan.
public struct PlanLine: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<PlanLine>

    /// The server takes one to this many characters.
    public static let textLimit = 200
    /// And sends this many of a plan, the newest.
    public static let most = 100

    public let id: ID
    public var authorID: SocialProfile.ID
    public var text: String
    public var at: Date

    public init(id: ID, authorID: SocialProfile.ID, text: String, at: Date) {
        self.id = id
        self.authorID = authorID
        self.text = text
        self.at = at
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case authorID = "author_id"
        case text, at
    }
}

/// A line on its way up.
public struct PlanLineDraft: Identifiable, Hashable, Codable, Sendable {
    public let id: PlanLine.ID
    public var planID: SharedPlan.ID
    public var text: String

    public init(id: PlanLine.ID = .init(SocialPaths.newID()), planID: SharedPlan.ID, text: String) {
        self.id = id
        self.planID = planID
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case planID = "plan_id"
        case text
    }
}

/// What the maker of a plan says. The same identifier again changes the plan
/// that is there. A settled one with another time or other places is open again.
public struct PlanDraft: Identifiable, Hashable, Codable, Sendable {
    public let id: SharedPlan.ID
    public var startsAt: Date
    public var options: [SharedPlan.Option]
    /// Friends to ask, without the maker.
    public var people: [SocialProfile.ID]
    /// Those of them the user just added, who are asked again if they had left
    /// the plan. Left `nil`, the store fills it in when the draft is queued:
    /// everybody who wasn't on the plan as this phone last had it. A page that
    /// was open for a while knows better whom the user put on.
    public var again: [SocialProfile.ID]?

    /// Whether the server could take it: a time ahead, one to three places, one to eleven friends.
    public func isComplete(now: Date) -> Bool {
        (1...SharedPlan.mostPlaces).contains(options.count) && (1...SharedPlan.mostFriends).contains(Set(people).count)
            && startsAt > now && startsAt <= now + SharedPlan.furthestAhead
    }

    public init(id: SharedPlan.ID = .init(SocialPaths.newID()), startsAt: Date, options: [SharedPlan.Option], people: [SocialProfile.ID]) {
        self.id = id
        self.startsAt = startsAt
        self.options = options
        self.people = people
    }

    /// The plan as it is, to be changed.
    public init(_ plan: SharedPlan) {
        self.init(id: plan.id, startsAt: plan.startsAt, options: plan.options, people: plan.people.map(\.id).filter { $0 != plan.ownerID })
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case startsAt = "starts_at"
        case options, people, again
    }

    /// One that waited in the outbox from before has nobody to ask again.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(SharedPlan.ID.self, forKey: .id)
        startsAt = try container.decode(Date.self, forKey: .startsAt)
        options = try container.decode([SharedPlan.Option].self, forKey: .options)
        people = try container.decode([SocialProfile.ID].self, forKey: .people)
        again = try container.decodeIfPresent([SocialProfile.ID].self, forKey: .again)
    }
}

/// A line left at a place for one friend. Sealed until they have been there:
/// until then they get who and where, and no words.
public struct LeftNote: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<LeftNote>

    /// The server takes one to this many characters.
    public static let textLimit = 140
    /// The reader hears of a note this long after it was left, and the writer
    /// of thanks this long after they were said. Either would say where the
    /// other one is now.
    public static let toldAfter: TimeInterval = 2 * 3600

    public let id: ID
    public var author: SocialProfile
    public var reader: SocialProfile
    public var spot: TogetherPlace
    /// `nil` for the reader while it is sealed.
    public var text: String?
    public var createdAt: Date
    /// Only the reader ever gets this. The writer isn't told: it would say
    /// that the reader is there now.
    public var openedAt: Date?
    /// The reader said thanks, which is how the writer learns it was read.
    public var thankedAt: Date?

    public init(
        id: ID, author: SocialProfile, reader: SocialProfile, spot: TogetherPlace, text: String?, createdAt: Date, openedAt: Date? = nil,
        thankedAt: Date? = nil
    ) {
        self.id = id
        self.author = author
        self.reader = reader
        self.spot = spot
        self.text = text
        self.createdAt = createdAt
        self.openedAt = openedAt
        self.thankedAt = thankedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, author, reader, text
        case createdAt = "created_at"
        case openedAt = "opened_at"
        case thankedAt = "thanked_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ID.self, forKey: .id)
        author = try container.decode(SocialProfile.self, forKey: .author)
        reader = try container.decode(SocialProfile.self, forKey: .reader)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        openedAt = try container.decodeIfPresent(Date.self, forKey: .openedAt)
        thankedAt = try container.decodeIfPresent(Date.self, forKey: .thankedAt)
        spot = try TogetherPlace(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try spot.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(author, forKey: .author)
        try container.encode(reader, forKey: .reader)
        try container.encodeIfPresent(text, forKey: .text)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(openedAt, forKey: .openedAt)
        try container.encodeIfPresent(thankedAt, forKey: .thankedAt)
    }
}

/// A note on its way up.
public struct NoteDraft: Identifiable, Hashable, Codable, Sendable {
    public let id: LeftNote.ID
    public var readerID: SocialProfile.ID
    public var spot: TogetherPlace
    public var text: String

    public init(id: LeftNote.ID = .init(SocialPaths.newID()), readerID: SocialProfile.ID, spot: TogetherPlace, text: String) {
        self.id = id
        self.readerID = readerID
        self.spot = spot
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case readerID = "reader_id"
        case spot, text
    }
}

/// A private line about one visit, between whoever made the visit and one friend.
public struct VisitReply: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<VisitReply>

    /// The server takes one to this many characters.
    public static let textLimit = 200

    public let id: ID
    public var visitID: SharedVisit.ID
    /// The one of the two who isn't the visit's author.
    public var guestID: SocialProfile.ID
    public var senderID: SocialProfile.ID
    public var text: String
    public var createdAt: Date

    public init(id: ID, visitID: SharedVisit.ID, guestID: SocialProfile.ID, senderID: SocialProfile.ID, text: String, createdAt: Date) {
        self.id = id
        self.visitID = visitID
        self.guestID = guestID
        self.senderID = senderID
        self.text = text
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case visitID = "visit_id"
        case guestID = "guest_id"
        case senderID = "sender_id"
        case text
        case createdAt = "created_at"
    }
}

/// A reply on its way up.
public struct ReplyDraft: Identifiable, Hashable, Codable, Sendable {
    public let id: VisitReply.ID
    public var visitID: SharedVisit.ID
    public var guestID: SocialProfile.ID
    public var text: String

    public init(id: VisitReply.ID = .init(SocialPaths.newID()), visitID: SharedVisit.ID, guestID: SocialProfile.ID, text: String) {
        self.id = id
        self.visitID = visitID
        self.guestID = guestID
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case visitID = "visit_id"
        case guestID = "guest_id"
        case text
    }
}

/// One of the up to four places on someone's profile.
public struct Favourite: Hashable, Codable, Sendable {
    public static let most = 4

    public var userID: SocialProfile.ID
    /// 0 to 3.
    public var position: Int
    public var spot: TogetherPlace

    public init(userID: SocialProfile.ID, position: Int, spot: TogetherPlace) {
        self.userID = userID
        self.position = position
        self.spot = spot
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case position
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decode(SocialProfile.ID.self, forKey: .userID)
        position = try container.decode(Int.self, forKey: .position)
        spot = try TogetherPlace(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try spot.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userID, forKey: .userID)
        try container.encode(position, forKey: .position)
    }
}

/// The answer of `together()`: whole lists each time, never changes.
public struct Together: Hashable, Codable, Sendable {
    public var plans: [SharedPlan]
    public var notes: [LeftNote]
    public var replies: [VisitReply]
    /// Friends' and the user's own.
    public var favourites: [Favourite]
    /// Plans in which somebody this user blocked is as well. Only they are told.
    public var plansWithBlocked: Set<SharedPlan.ID>
    public var serverTime: Date

    public init(
        plans: [SharedPlan] = [], notes: [LeftNote] = [], replies: [VisitReply] = [], favourites: [Favourite] = [],
        plansWithBlocked: Set<SharedPlan.ID> = [], serverTime: Date
    ) {
        self.plans = plans
        self.notes = notes
        self.replies = replies
        self.favourites = favourites
        self.plansWithBlocked = plansWithBlocked
        self.serverTime = serverTime
    }

    private enum CodingKeys: String, CodingKey {
        case plans, notes, replies, favourites
        case plansWithBlocked = "plans_with_blocked"
        case serverTime = "server_time"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plans = try container.decode([SharedPlan].self, forKey: .plans)
        notes = try container.decode([LeftNote].self, forKey: .notes)
        replies = try container.decode([VisitReply].self, forKey: .replies)
        favourites = try container.decode([Favourite].self, forKey: .favourites)
        // Not in an answer this phone kept from before.
        plansWithBlocked = try container.decodeIfPresent(Set<SharedPlan.ID>.self, forKey: .plansWithBlocked) ?? []
        serverTime = try container.decode(Date.self, forKey: .serverTime)
    }
}

/// One thing the user did, on its way up. Identifiers are made on the phone,
/// so sending the same one twice leaves the server as sending it once.
public enum TogetherChange: Hashable, Codable, Sendable {
    case savePlan(PlanDraft)
    case answerPlan(SharedPlan.ID, SharedPlan.Answer, votes: [SharedPlan.Option.ID])
    case settlePlan(SharedPlan.ID, SharedPlan.Option.ID)
    case cancelPlan(SharedPlan.ID)
    case leavePlan(SharedPlan.ID)
    case sayInPlan(PlanLineDraft)
    case removePlanLine(PlanLine.ID)
    case leaveNote(NoteDraft)
    /// Asks for the words of a note whose place the reader has been to.
    case openNote(LeftNote.ID)
    case thankNote(LeftNote.ID)
    case removeNote(LeftNote.ID)
    case sendReply(ReplyDraft)
    case removeReply(VisitReply.ID)
    /// All of them, in order. An empty list clears them.
    case setFavourites([TogetherPlace])
}
