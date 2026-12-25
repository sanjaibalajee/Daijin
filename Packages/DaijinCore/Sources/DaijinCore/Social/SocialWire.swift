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

    public init(id: ID, handle: String, displayName: String, avatarPath: String? = nil) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.avatarPath = avatarPath
    }

    private enum CodingKeys: String, CodingKey {
        case id, handle
        case displayName = "display_name"
        case avatarPath = "avatar_path"
    }
}

/// What the user types to become a profile, with the two confirmations the
/// server refuses to do without.
public struct ProfileDraft: Hashable, Codable, Sendable {
    public var handle: String
    public var displayName: String
    /// When the user said they are 18 or older.
    public var adultConfirmedAt: Date
    /// When the user agreed to the list of what is uploaded.
    public var consentAt: Date

    public init(handle: String, displayName: String, adultConfirmedAt: Date, consentAt: Date) {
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
    }
}

/// Who is signed in on this phone. Handle and name are empty until the profile
/// is made, which the server wants before anything else.
public struct SocialSession: Hashable, Codable, Sendable {
    public var userID: SocialProfile.ID
    public var handle: String?
    public var displayName: String?

    public var hasProfile: Bool { handle != nil }

    public init(userID: SocialProfile.ID, handle: String? = nil, displayName: String? = nil) {
        self.userID = userID
        self.handle = handle
        self.displayName = displayName
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case handle
        case displayName = "display_name"
    }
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

/// How a place is told to the server: where it was found, its identifier
/// there, and the journal's own name for it. For an Apple place that is the
/// user's label and the coordinate of their photo, never Apple's own data.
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
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Lowercase, such as "chennai".
    public var city: String?
    /// A `PlaceCategory` by its raw value.
    public var category: String?

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    /// A kind this version doesn't know is still a place.
    public var placeCategory: PlaceCategory { category.flatMap(PlaceCategory.init(rawValue:)) ?? .other }

    public init(provider: Provider, providerPlaceID: String?, name: String, coordinate: Coordinate, city: String? = nil, category: String? = nil) {
        self.provider = provider
        self.providerPlaceID = provider == .manual ? nil : providerPlaceID
        self.name = name
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.city = city
        self.category = category
    }

    /// The reference for a place in the journal. The name is the catalogue's or
    /// the user's own label; nothing here comes from the ledger.
    public init(_ place: Place) {
        let name = String(place.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let found: (Provider, String?) = if let seedID = place.origin.seedID, !seedID.isEmpty {
            (.seed, seedID)
        } else if let appleID = place.appleID, !appleID.isEmpty {
            (.apple, appleID)
        } else {
            (.manual, nil)
        }
        self.init(
            provider: found.0, providerPlaceID: found.1, name: name.isEmpty ? place.category.name : name, coordinate: place.coordinate,
            city: place.city?.rawValue, category: place.category.rawValue
        )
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
/// There is no coordinate of the person and nothing about a payment.
public struct VisitUpload: Identifiable, Hashable, Codable, Sendable {
    /// The server takes notes up to this long.
    public static let noteLimit = 280

    /// Made on the phone from the journal's own identifier.
    public let id: SharedVisit.ID
    public var place: PlaceReference
    public var visitedAt: Date
    public var note: String
    public var photoPath: String
    public var thumbPath: String
    /// A tombstone: friends' phones drop the visit, and the files are removed.
    public var isDeleted: Bool

    public init(
        id: SharedVisit.ID, place: PlaceReference, visitedAt: Date, note: String = "", photoPath: String, thumbPath: String,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.place = place
        self.visitedAt = visitedAt
        self.note = note
        self.photoPath = photoPath
        self.thumbPath = thumbPath
        self.isDeleted = isDeleted
    }

    /// What is left of it once deleted: enough to find the row and its files.
    public var tombstone: VisitUpload {
        var copy = self
        copy.note = ""
        copy.isDeleted = true
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case id, place
        case visitedAt = "visited_at"
        case note
        case photoPath = "photo_path"
        case thumbPath = "thumb_path"
        case isDeleted = "deleted"
    }
}

/// The only reaction there is.
public struct Reaction: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case paw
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

    public let id: ID
    public var userID: SocialProfile.ID
    public var placeID: SharedPlace.ID
    public var visitedAt: Date
    /// Two hours after it started, set by the server.
    public var visibleAt: Date
    public var note: String?
    public var photoPath: String?
    public var thumbPath: String?
    public var updatedAt: Date
    /// Taken out of friends' sight after reports. Only its owner still gets it.
    public var isHidden: Bool
    public var reactions: [Reaction]

    public init(
        id: ID, userID: SocialProfile.ID, placeID: SharedPlace.ID, visitedAt: Date, visibleAt: Date, note: String? = nil,
        photoPath: String? = nil, thumbPath: String? = nil, updatedAt: Date, isHidden: Bool = false, reactions: [Reaction] = []
    ) {
        self.id = id
        self.userID = userID
        self.placeID = placeID
        self.visitedAt = visitedAt
        self.visibleAt = visibleAt
        self.note = note
        self.photoPath = photoPath
        self.thumbPath = thumbPath
        self.updatedAt = updatedAt
        self.isHidden = isHidden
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
        case updatedAt = "updated_at"
        case isHidden = "hidden"
        case reactions
    }
}

/// Telling the moderator about a visit or a person.
public struct SocialReport: Hashable, Codable, Sendable {
    public enum TargetType: String, Codable, Sendable {
        case visit
        case profile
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

        public init(id: SharedVisit.ID) {
            self.id = id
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
    /// For the next call. `nil` while there has never been anything to read.
    public var nextCursor: SocialCursor?
    public var hasMore: Bool
    public var serverTime: Date

    public init(
        visits: [SharedVisit] = [], tombstones: [Tombstone] = [], places: [SharedPlace] = [], profiles: [SocialProfile] = [],
        friendships: [Friendship] = [], nextCursor: SocialCursor? = nil, hasMore: Bool = false, serverTime: Date
    ) {
        self.visits = visits
        self.tombstones = tombstones
        self.places = places
        self.profiles = profiles
        self.friendships = friendships
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.serverTime = serverTime
    }

    private enum CodingKeys: String, CodingKey {
        case visits, tombstones, places, profiles, friendships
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
