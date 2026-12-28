import Foundation

// Everything in this file is exactly what leaves the phone or comes back from
// the server, with the server's own key names. None of it has a field for what
// anything cost, which account or card paid, what a bank printed, or an email
// address, and a test reads the encoded keys to keep it that way.

/// Someone on Daijin, as far as others may see them.
public struct SocialProfile: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<SocialProfile>

    /// The server's identifier for the person, a lowercase UUID.
    public let id: ID
    public var handle: String
    public var displayName: String
    public var avatarPath: String?
    /// One line about themselves, or nothing.
    public var about: String

    /// The server takes a line up to this long, by `ServerText.length` as all of these.
    public static let aboutLimit = 80
    /// And a name up to this long.
    public static let nameLimit = 40

    public init(id: ID, handle: String, displayName: String, avatarPath: String? = nil, about: String = "") {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.avatarPath = avatarPath
        self.about = about
    }

    private enum CodingKeys: String, CodingKey {
        case id, handle
        case displayName = "display_name"
        case avatarPath = "avatar_path"
        case about
    }

    /// An answer written down before there was a line has none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ID.self, forKey: .id)
        handle = try container.decode(String.self, forKey: .handle)
        displayName = try container.decode(String.self, forKey: .displayName)
        avatarPath = try container.decodeIfPresent(String.self, forKey: .avatarPath)
        about = try container.decodeIfPresent(String.self, forKey: .about) ?? ""
    }
}

/// What the user types to become a profile, with the two confirmations the
/// server refuses to do without.
public struct ProfileDraft: Hashable, Codable, Sendable {
    public var handle: String
    public var displayName: String
    /// When the user said they are 18 or older. `nil` changes a profile that
    /// is there already and leaves both times as the server has them: said on
    /// another iPhone, they aren't known on this one.
    public var adultConfirmedAt: Date?
    /// When the user agreed to the list of what is uploaded. `nil` as above.
    public var consentAt: Date?
    /// One line about oneself. `nil` leaves it as the server has it, empty takes it away.
    public var about: String?

    /// Whether the server can make a new profile from this.
    public var isComplete: Bool { adultConfirmedAt != nil && consentAt != nil }

    public init(handle: String, displayName: String, about: String? = nil, adultConfirmedAt: Date? = nil, consentAt: Date? = nil) {
        self.about = about
        self.handle = handle
        self.displayName = displayName
        self.adultConfirmedAt = adultConfirmedAt
        self.consentAt = consentAt
    }

    private enum CodingKeys: String, CodingKey {
        case handle
        case displayName = "display_name"
        case adultConfirmedAt = "adult_confirmed_at"
        case consentAt = "consent_at"
        case about
    }
}

/// Who is signed in on this phone. Handle and name are empty until the profile
/// is made, which the server wants before anything else.
public struct SocialSession: Hashable, Codable, Sendable {
    public var userID: SocialProfile.ID
    public var handle: String?
    public var displayName: String?
    /// When the profile was made, on whichever phone. `nil` when not known here.
    public var joinedAt: Date?
    /// Whether people who search find this one. `nil` when the server wasn't
    /// asked; `MyProfile` has it as last heard.
    public var isFindable: Bool?
    /// Which `Agreement.version` the user said yes to. `nil` when the server
    /// has never said.
    public var consentVersion: Int?

    public var hasProfile: Bool { handle != nil }
    /// More is uploaded than the user once agreed to: they are asked again.
    public var needsAgreement: Bool { hasProfile && consentVersion.map { $0 < Agreement.version } == true }

    public init(
        userID: SocialProfile.ID, handle: String? = nil, displayName: String? = nil, joinedAt: Date? = nil, isFindable: Bool? = nil,
        consentVersion: Int? = nil
    ) {
        self.userID = userID
        self.handle = handle
        self.displayName = displayName
        self.joinedAt = joinedAt
        self.isFindable = isFindable
        self.consentVersion = consentVersion
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case handle
        case displayName = "display_name"
        case joinedAt = "created_at"
        case isFindable = "findable"
        case consentVersion = "consent_version"
    }
}

/// What the server says about a handle before anyone tries to take it.
public enum HandleStatus: String, Codable, Sendable {
    case free
    /// Someone has it, or gave it up in the last ninety days.
    case taken
    /// Too short, or a word the server doesn't take.
    case notAllowed = "not_allowed"
    /// The user changed theirs in the last thirty days.
    case tooSoon = "too_soon"
    case yours
}

/// What Sign in with Apple hands the app, passed on unread. Printing one shows
/// nothing.
public struct AppleCredential: Hashable, Codable, Sendable, CustomStringConvertible, CustomReflectable {
    public var identityToken: String
    /// The unhashed nonce whose hash went into the request to Apple.
    public var nonce: String
    /// Sent once after sign-in so the account can be revoked at Apple when it
    /// is deleted.
    public var authorizationCode: String?

    public init(identityToken: String, nonce: String, authorizationCode: String? = nil) {
        self.identityToken = identityToken
        self.nonce = nonce
        self.authorizationCode = authorizationCode
    }

    public init(identityToken: Data, nonce: String, authorizationCode: Data? = nil) {
        self.init(
            identityToken: String(decoding: identityToken, as: UTF8.self), nonce: nonce,
            authorizationCode: authorizationCode.map { String(decoding: $0, as: UTF8.self) }
        )
    }

    public var description: String { "AppleCredential(private)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    private enum CodingKeys: String, CodingKey {
        case identityToken = "id_token"
        case nonce
        case authorizationCode = "authorization_code"
    }
}

/// One mutual friendship, or the request for one, seen from this phone.
public struct Friendship: Identifiable, Hashable, Codable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Asked and not answered. Gives neither side anything.
        case pending
        case accepted
    }

    /// The other person.
    public var userID: SocialProfile.ID
    public var status: Status
    public var isRequestedByMe: Bool
    public var createdAt: Date
    public var acceptedAt: Date?

    public var id: SocialProfile.ID { userID }

    public init(userID: SocialProfile.ID, status: Status, isRequestedByMe: Bool, createdAt: Date, acceptedAt: Date? = nil) {
        self.userID = userID
        self.status = status
        self.isRequestedByMe = isRequestedByMe
        self.createdAt = createdAt
        self.acceptedAt = acceptedAt
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case status
        case isRequestedByMe = "requested_by_me"
        case createdAt = "created_at"
        case acceptedAt = "accepted_at"
    }
}

/// How a place is told to the server, and how the server tells it back.
///
/// - A starter place is its identifier in the catalogue and nothing else. The
///   server already has the catalogue; a phone can't name or move one.
/// - An Apple place is Apple's identifier and the city. Its name, coordinate
///   and kind are Apple's and never leave the phone: a friend's phone looks
///   the place up from the identifier. What is the user's own (where their
///   photo was taken, a name they typed) travels with the visit.
/// - A manual place is the user's own name and spot.
public struct PlaceReference: Hashable, Codable, Sendable {
    public enum Provider: String, Codable, Sendable {
        case seed
        case apple
        case manual
    }

    /// The server takes names up to this long.
    public static let nameLimit = 80

    public var provider: Provider
    /// The starter catalogue's identifier or Apple's. None for a manual place.
    public var providerPlaceID: String?
    /// The catalogue's name, or the user's own for a manual place. Never
    /// there for an Apple place.
    public var name: String?
    public var latitude: Double?
    public var longitude: Double?
    /// Lowercase, such as "chennai".
    public var city: String?
    /// A `PlaceCategory` by its raw value.
    public var category: String?

    /// Where it is, when the server may say: a starter or a manual place.
    public var coordinate: Coordinate? {
        guard let latitude, let longitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    /// A kind this version doesn't know is still a place.
    public var placeCategory: PlaceCategory { category.flatMap(PlaceCategory.init(rawValue:)) ?? .other }

    public init(
        provider: Provider, providerPlaceID: String?, name: String? = nil, coordinate: Coordinate? = nil, city: String? = nil,
        category: String? = nil
    ) {
        self.provider = provider
        self.providerPlaceID = provider == .manual ? nil : providerPlaceID
        self.name = name
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.city = city
        self.category = category
    }

    /// What the phone tells the server about a place in the journal. For a
    /// starter place that is its identifier, for an Apple place the identifier
    /// and the city, and only for a place the user added themselves a name and
    /// a spot. Nothing here comes from the ledger.
    public init(_ place: Place) {
        if let seedID = place.origin.seedID, !seedID.isEmpty {
            self.init(provider: .seed, providerPlaceID: seedID)
        } else if place.origin == .apple || place.appleID?.isEmpty == false {
            // The journal's name and coordinate for this place may be Apple's.
            self.init(provider: .apple, providerPlaceID: place.appleID, city: place.city?.rawValue)
        } else {
            // The editor keeps to the limit. One from before it did is still a place.
            let name = ServerText.shortened(place.name.trimmingCharacters(in: .whitespacesAndNewlines), to: Self.nameLimit)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.init(
                provider: .manual, providerPlaceID: nil, name: name.isEmpty ? place.category.name : name, coordinate: place.coordinate,
                city: place.city?.rawValue, category: place.category.rawValue
            )
        }
    }

    /// This reference cut down to what a phone may send for its provider,
    /// whatever else it holds: the server's own description of a starter place
    /// has a name, and the phone's has none.
    public var asSent: PlaceReference {
        switch provider {
        case .seed: PlaceReference(provider: .seed, providerPlaceID: providerPlaceID)
        case .apple: PlaceReference(provider: .apple, providerPlaceID: providerPlaceID, city: city)
        case .manual: self
        }
    }

    /// Whether both mean the same starter or Apple place.
    public func isSameListing(as other: PlaceReference) -> Bool {
        provider != .manual && provider == other.provider && providerPlaceID != nil && providerPlaceID == other.providerPlaceID
    }

    private enum CodingKeys: String, CodingKey {
        case provider
        case providerPlaceID = "provider_place_id"
        case name
        case latitude = "lat"
        case longitude = "lng"
        case city, category
    }
}

/// A place as the server knows it. Its identifier is the server's, and so is
/// which two references are the same place.
public struct SharedPlace: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<SharedPlace>

    public let id: ID
    public var reference: PlaceReference

    public init(id: ID, reference: PlaceReference) {
        self.id = id
        self.reference = reference
    }

    private enum CodingKeys: String, CodingKey { case id }

    /// One flat object, as the server sends it.
    public init(from decoder: any Decoder) throws {
        id = try decoder.container(keyedBy: CodingKeys.self).decode(ID.self, forKey: .id)
        reference = try PlaceReference(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try reference.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
    }
}

/// A visit on its way up: a place, a time, one line and the two photo paths.
/// At an Apple place, where the server holds no name and no spot, it also
/// carries where the user's photo was taken and the name they typed, if any.
/// Nothing about a payment.
public struct VisitUpload: Identifiable, Hashable, Codable, Sendable {
    /// The server takes notes up to this long.
    public static let noteLimit = 280
    /// And the user's own name for an Apple place up to this long.
    public static let labelLimit = 80

    /// Made on the phone from the journal's own identifier.
    public let id: SharedVisit.ID
    public var place: PlaceReference
    public var visitedAt: Date
    public var note: String
    public var photoPath: String
    public var thumbPath: String
    /// Where the user's own photo was taken. Only at an Apple place, and only
    /// if the camera had a fix. Never Apple's coordinate for the place.
    public var latitude: Double?
    public var longitude: Double?
    /// The name the user typed for an Apple place. Never Apple's name for it.
    public var placeLabel: String?
    /// Which friends it is for.
    public var audience: SharedVisit.Audience
    /// A tombstone: friends' phones drop the visit, and the files are removed.
    public var isDeleted: Bool

    public var coordinate: Coordinate? {
        guard let latitude, let longitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    public init(
        id: SharedVisit.ID, place: PlaceReference, visitedAt: Date, note: String = "", photoPath: String, thumbPath: String,
        coordinate: Coordinate? = nil, placeLabel: String? = nil, audience: SharedVisit.Audience = .friends, isDeleted: Bool = false
    ) {
        self.id = id
        self.place = place
        self.visitedAt = visitedAt
        self.note = note
        self.photoPath = photoPath
        self.thumbPath = thumbPath
        // Anywhere but an Apple place the server has both already.
        latitude = place.provider == .apple ? coordinate?.latitude : nil
        longitude = place.provider == .apple ? coordinate?.longitude : nil
        self.placeLabel = place.provider == .apple ? placeLabel : nil
        self.audience = audience
        self.isDeleted = isDeleted
    }

    /// The outbox keeps these as JSON. One written before there were close
    /// friends was for all of them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(SharedVisit.ID.self, forKey: .id)
        place = try container.decode(PlaceReference.self, forKey: .place)
        visitedAt = try container.decode(Date.self, forKey: .visitedAt)
        note = try container.decode(String.self, forKey: .note)
        photoPath = try container.decode(String.self, forKey: .photoPath)
        thumbPath = try container.decode(String.self, forKey: .thumbPath)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        placeLabel = try container.decodeIfPresent(String.self, forKey: .placeLabel)
        audience = try container.decodeIfPresent(SharedVisit.Audience.self, forKey: .audience) ?? .friends
        isDeleted = try container.decode(Bool.self, forKey: .isDeleted)
    }

    /// What is left of it once deleted: enough to find the row and its files.
    /// No line, no spot, no label, and of the place only which listing it was.
    public var tombstone: VisitUpload {
        var copy = self
        copy.note = ""
        copy.latitude = nil
        copy.longitude = nil
        copy.placeLabel = nil
        copy.place = place.provider == .manual ? PlaceReference(provider: .manual, providerPlaceID: nil) : place.asSent
        copy.isDeleted = true
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case id, place
        case visitedAt = "visited_at"
        case note
        case photoPath = "photo_path"
        case thumbPath = "thumb_path"
        case latitude = "lat"
        case longitude = "lng"
        case placeLabel = "place_label"
        case audience
        case isDeleted = "deleted"
    }
}

/// A paw says "nice". A want says "I want to go there too", and the place is
/// then on that person's own list.
public struct Reaction: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case paw
        case want
    }

    public var userID: SocialProfile.ID
    public var kind: Kind
    public var createdAt: Date

    public init(userID: SocialProfile.ID, kind: Kind = .paw, createdAt: Date) {
        self.userID = userID
        self.kind = kind
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case kind
        case createdAt = "created_at"
    }
}

/// Giving a paw to a visit, or taking it back.
public struct ReactionChange: Hashable, Codable, Sendable {
    public var visitID: SharedVisit.ID
    public var kind: Reaction.Kind
    public var isRemoved: Bool

    public init(visitID: SharedVisit.ID, kind: Reaction.Kind = .paw, isRemoved: Bool = false) {
        self.visitID = visitID
        self.kind = kind
        self.isRemoved = isRemoved
    }

    private enum CodingKeys: String, CodingKey {
        case visitID = "visit_id"
        case kind
        case isRemoved = "removed"
    }
}

/// A visit as the server sends it back: mine from any phone, or a friend's
/// once its two hours have passed.
public struct SharedVisit: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<SharedVisit>

    /// Which friends a visit is for.
    public enum Audience: String, Codable, Sendable {
        case friends
        /// Only those on the user's own list. Nobody else learns that it exists.
        case close
    }

    public let id: ID
    public var userID: SocialProfile.ID
    public var placeID: SharedPlace.ID
    public var visitedAt: Date
    /// When friends may read it, set by the server: two hours after the latest
    /// of when it happened, when the server first had it, and when its photo
    /// last changed.
    public var visibleAt: Date
    public var note: String?
    public var photoPath: String?
    public var thumbPath: String?
    /// At an Apple place: where the author's photo was taken.
    public var latitude: Double?
    public var longitude: Double?
    /// At an Apple place: the author's own name for it, if they typed one.
    public var placeLabel: String?
    public var updatedAt: Date
    /// Taken out of friends' sight after reports. Only its owner still gets it.
    public var isHidden: Bool
    /// Said to its owner alone. Of a friend's visit the server never tells
    /// who else may see it, and there is nothing here.
    public var audience: Audience?
    /// Counts how often it was decided who sees it. To its owner alone, as `audience`.
    public var revision: Int?
    public var reactions: [Reaction]

    public var coordinate: Coordinate? {
        guard let latitude, let longitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    public init(
        id: ID, userID: SocialProfile.ID, placeID: SharedPlace.ID, visitedAt: Date, visibleAt: Date, note: String? = nil,
        photoPath: String? = nil, thumbPath: String? = nil, coordinate: Coordinate? = nil, placeLabel: String? = nil, updatedAt: Date,
        isHidden: Bool = false, audience: Audience? = nil, revision: Int? = nil, reactions: [Reaction] = []
    ) {
        self.id = id
        self.userID = userID
        self.placeID = placeID
        self.visitedAt = visitedAt
        self.visibleAt = visibleAt
        self.note = note
        self.photoPath = photoPath
        self.thumbPath = thumbPath
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.placeLabel = placeLabel
        self.updatedAt = updatedAt
        self.isHidden = isHidden
        self.audience = audience
        self.revision = revision
        self.reactions = reactions
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case placeID = "place_id"
        case visitedAt = "visited_at"
        case visibleAt = "visible_at"
        case note
        case photoPath = "photo_path"
        case thumbPath = "thumb_path"
        case latitude = "lat"
        case longitude = "lng"
        case placeLabel = "place_label"
        case updatedAt = "updated_at"
        case isHidden = "hidden"
        case audience, revision, reactions
    }
}

/// Telling the moderator about a visit, a person, or a line someone wrote to
/// the user alone.
public struct SocialReport: Hashable, Codable, Sendable {
    public enum TargetType: String, Codable, Sendable {
        case visit
        case profile
        case note
        case reply
        case planLine = "plan_line"
    }

    /// The server takes reasons from one character up to this many.
    public static let reasonLimit = 500

    public var targetType: TargetType
    public var targetID: String
    public var reason: String

    public static func visit(_ id: SharedVisit.ID, reason: String) -> SocialReport {
        SocialReport(targetType: .visit, targetID: id.rawValue, reason: reason)
    }

    public static func profile(_ id: SocialProfile.ID, reason: String) -> SocialReport {
        SocialReport(targetType: .profile, targetID: id.rawValue, reason: reason)
    }

    public static func note(_ id: LeftNote.ID, reason: String) -> SocialReport {
        SocialReport(targetType: .note, targetID: id.rawValue, reason: reason)
    }

    public static func reply(_ id: VisitReply.ID, reason: String) -> SocialReport {
        SocialReport(targetType: .reply, targetID: id.rawValue, reason: reason)
    }

    public static func planLine(_ id: PlanLine.ID, reason: String) -> SocialReport {
        SocialReport(targetType: .planLine, targetID: id.rawValue, reason: reason)
    }

    private enum CodingKeys: String, CodingKey {
        case targetType = "target_type"
        case targetID = "target_id"
        case reason
    }
}

/// Someone this user blocked, for the "Blocked" list. A blocked profile can't
/// be read any other way.
public struct BlockedProfile: Identifiable, Hashable, Codable, Sendable {
    public let id: SocialProfile.ID
    public var handle: String
    public var displayName: String
    public var blockedAt: Date

    public init(id: SocialProfile.ID, handle: String, displayName: String, blockedAt: Date) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.blockedAt = blockedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, handle
        case displayName = "display_name"
        case blockedAt = "blocked_at"
    }
}

/// Where this phone's notifications go.
public struct PushRegistration: Hashable, Codable, Sendable {
    public enum Environment: String, Codable, Sendable {
        case sandbox
        case production

        /// Which of Apple's two push services this build's tokens are for.
        ///
        /// - Parameter provision: The `embedded.mobileprovision` inside the
        ///   app. A build from the App Store has none, and is production.
        public init(provision: Data?) {
            guard let provision else { self = .production; return }
            // A signed envelope around a property list, whose text stands in it as it is.
            let text = String(decoding: provision, as: UTF8.self)
            self = text.firstMatch(of: /<key>aps-environment<\/key>\s*<string>development<\/string>/) != nil ? .sandbox : .production
        }
    }

    /// The app's own identifier for this install, 8 to 64 letters, digits and hyphens.
    public var deviceID: String
    /// Apple's device token as lowercase hex.
    public var token: String
    public var environment: Environment

    public init(deviceID: String, token: String, environment: Environment) {
        self.deviceID = deviceID
        self.token = token
        self.environment = environment
    }

    public init(deviceID: String, token: Data, environment: Environment) {
        self.init(deviceID: deviceID, token: token.map { String(format: "%02x", $0) }.joined(), environment: environment)
    }

    private enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case token = "apns_token"
        case environment
    }
}

/// How far a phone has read. The server's own text, handed back untouched: its
/// times are finer than a `Date` can carry.
public struct SocialCursor: Hashable, Codable, Sendable {
    public var at: String
    public var id: String

    public init(at: String, id: String) {
        self.at = at
        self.id = id
    }
}

/// One page of what changed for this user since a cursor, oldest first.
public struct SocialChanges: Hashable, Codable, Sendable {
    public struct Tombstone: Hashable, Codable, Sendable {
        public var id: SharedVisit.ID
        /// As `SharedVisit.revision`, for the user's own.
        public var revision: Int?

        public init(id: SharedVisit.ID, revision: Int? = nil) {
            self.id = id
            self.revision = revision
        }
    }

    public var visits: [SharedVisit]
    /// Visits that are gone: deleted, hidden, or switched to "Only me".
    public var tombstones: [Tombstone]
    /// The places of this page's visits.
    public var places: [SharedPlace]
    /// Whole lists each time, not changes: someone missing is no longer there.
    public var profiles: [SocialProfile]
    public var friendships: [Friendship]
    /// Who is on the user's own list of close friends. Nobody else gets this,
    /// and no answer says that the user is on somebody's.
    public var closeFriends: [SocialProfile.ID]
    /// The moderator has stopped this account. Said to the user alone.
    public var isSuspended: Bool
    /// For the next call. `nil` while there has never been anything to read.
    public var nextCursor: SocialCursor?
    public var hasMore: Bool
    public var serverTime: Date

    public init(
        visits: [SharedVisit] = [], tombstones: [Tombstone] = [], places: [SharedPlace] = [], profiles: [SocialProfile] = [],
        friendships: [Friendship] = [], closeFriends: [SocialProfile.ID] = [], isSuspended: Bool = false, nextCursor: SocialCursor? = nil, hasMore: Bool = false, serverTime: Date
    ) {
        self.visits = visits
        self.tombstones = tombstones
        self.places = places
        self.profiles = profiles
        self.friendships = friendships
        self.closeFriends = closeFriends
        self.isSuspended = isSuspended
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.serverTime = serverTime
    }

    private enum CodingKeys: String, CodingKey {
        case visits, tombstones, places, profiles, friendships
        case closeFriends = "close_friends"
        case isSuspended = "suspended"
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
        case serverTime = "server_time"
    }
}

/// One thing the outbox sends. Sending the same one twice leaves the server
/// as sending it once.
public enum SocialChange: Hashable, Sendable {
    case visit(VisitUpload)
    case reaction(ReactionChange)

    /// The visit it is about.
    public var id: SharedVisit.ID {
        switch self {
        case .visit(let upload): upload.id
        case .reaction(let change): change.visitID
        }
    }
}
