import Foundation

// The server in `backend/supabase/`, as the phone speaks to it: the names of
// its tables and functions, every row and argument the phone sends, and every
// answer it reads. All of it is plain data with the SQL's own names, so the
// adapter in the app only moves it over HTTP and a test can hold each key
// against the migrations.
//
// Nothing here has a field for what anything cost, which account or card
// paid, what a bank printed, or an email address.

/// What the phone sends to and reads from the places server.
public enum SupabaseRows {
    /// The one private photo bucket.
    public static let bucket = "moments"

    public enum Table: String, Sendable, CaseIterable {
        case profiles
        case visits
        case reactions
        case pushTokens = "push_tokens"
        case noticeChoices = "notice_choices"

        /// The columns an upsert is matched on.
        public var conflictColumns: String {
            switch self {
            case .profiles, .visits: "id"
            case .reactions: "visit_id,user_id,kind"
            case .pushTokens: "user_id,device_id"
            case .noticeChoices: "user_id"
            }
        }
    }

    /// The functions under `/rest/v1/rpc/`.
    public enum Function: String, Sendable, CaseIterable {
        case upsertPlace = "upsert_place"
        case saveVisit = "save_visit"
        case setCloseFriend = "set_close_friend"
        case findProfiles = "find_profiles"
        case invitedProfile = "invited_profile"
        case handleStatus = "handle_status"
        case requestFriend = "request_friend"
        case acceptFriend = "accept_friend"
        case removeFriend = "remove_friend"
        case blockUser = "block_user"
        case unblockUser = "unblock_user"
        case blockedProfiles = "blocked_profiles"
        case report
        case changesSince = "changes_since"
        case together
        case savePlan = "save_plan"
        case answerPlan = "answer_plan"
        case settlePlan = "settle_plan"
        case cancelPlan = "cancel_plan"
        case leavePlan = "leave_plan"
        case leaveNote = "leave_note"
        case openNote = "open_note"
        case thankNote = "thank_note"
        case removeNote = "remove_note"
        case sendReply = "send_reply"
        case removeReply = "remove_reply"
        case setFavourites = "set_favourites"
        case sayInPlan = "say_in_plan"
        case removePlanLine = "remove_plan_line"
        case agree
        case exportMe = "export_me"
    }

    /// The functions under `/functions/v1/`.
    public enum EdgeFunction: String, Sendable, CaseIterable {
        case appleToken = "apple-token"
        case deleteAccount = "delete-account"
    }

    /// What is read of a profile. Never the two confirmation times.
    public static let profileColumns = "id,handle,display_name,avatar_path,about"

    /// The same of the user's own, with when they joined, whether a search finds them and which agreement they said yes to.
    public static let ownProfileColumns = profileColumns + ",created_at,findable,consent_version"

    /// What is read of the user's own choices of notices. Not who is silent:
    /// each phone knows that itself.

    /// Where the photo bucket stops a file.
    public static let photoContentType = "image/jpeg"
}

// MARK: - Times

extension SupabaseRows {
    /// A time as the phone writes it: UTC with milliseconds, which is as fine
    /// as the journal keeps them.
    public static func text(_ date: Date) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }

    /// Reads a time the way Postgres writes one into JSON:
    /// `2026-12-25T09:15:30.123456+00:00`, with one to nine digits after the
    /// seconds or none, a `T` or a space, and `Z` or any offset.
    ///
    /// A `Date` can't hold every microsecond, which is why the sync cursor is
    /// never read with this and goes back to the server as the text it was.
    public static func date(_ text: String) -> Date? {
        var digits = Digits(rest: text.utf8[...])
        guard let year = digits.number(4), digits.take("-"), let month = digits.number(2), digits.take("-"),
              let day = digits.number(2), digits.take("T") || digits.take(" ") || digits.take("t"),
              let hour = digits.number(2), digits.take(":"), let minute = digits.number(2), digits.take(":"),
              let second = digits.number(2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second <= 60 else { return nil }

        var fraction = 0.0
        if digits.take(".") {
            let before = digits.rest.count
            guard let value = digits.run(upTo: 9) else { return nil }
            fraction = Double(value) / pow(10, Double(before - digits.rest.count))
        }

        var offset = 0
        if digits.take("Z") || digits.take("z") {
            offset = 0
        } else {
            let sign = digits.take("+") ? 1 : digits.take("-") ? -1 : 0
            guard sign != 0, let hours = digits.number(2), hours < 24 else { return nil }
            var minutes = 0, seconds = 0
            if !digits.rest.isEmpty {
                _ = digits.take(":")
                guard let value = digits.number(2), value < 60 else { return nil }
                minutes = value
                if digits.take(":") {
                    guard let value = digits.number(2), value < 60 else { return nil }
                    seconds = value
                }
            }
            offset = sign * (hours * 3600 + minutes * 60 + seconds)
        }
        guard digits.rest.isEmpty else { return nil }

        let whole = daysSince1970(year: year, month: month, day: day) * 86_400 + hour * 3600 + minute * 60 + second - offset
        return Date(timeIntervalSince1970: Double(whole) + fraction)
    }

    /// Days from 1 January 1970 to a date in the calendar Postgres uses.
    private static func daysSince1970(year: Int, month: Int, day: Int) -> Int {
        let year = month <= 2 ? year - 1 : year
        let era = (year >= 0 ? year : year - 399) / 400
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    private struct Digits {
        var rest: Substring.UTF8View

        /// Exactly `count` digits.
        mutating func number(_ count: Int) -> Int? {
            guard rest.count >= count else { return nil }
            var value = 0
            for byte in rest.prefix(count) {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            rest = rest.dropFirst(count)
            return value
        }

        /// One digit or more, at most `limit`. Further digits are refused.
        mutating func run(upTo limit: Int) -> Int? {
            let count = rest.prefix { (48...57).contains($0) }.count
            guard (1...limit).contains(count) else { return nil }
            return number(count)
        }

        mutating func take(_ character: Character) -> Bool {
            guard let wanted = character.asciiValue, rest.first == wanted else { return false }
            rest = rest.dropFirst()
            return true
        }
    }

    /// A time in a row, read as Postgres wrote it.
    struct Timestamp: Decodable, Hashable, Sendable {
        var date: Date

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            guard let date = SupabaseRows.date(try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a time.")
            }
            self.date = date
        }
    }
}

// MARK: - Text the server measures

extension SupabaseRows {
    /// What a place is called, short enough for its column. Only for that: a
    /// visit goes up also from a place with an endless name. What the user
    /// writes goes whole or not at all (`ServerText`).
    static func placeName(_ text: String?, to limit: Int) -> String? {
        let line = ServerText.shortened(singleSpaced(text ?? ""), to: limit).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    /// Runs of spaces and line breaks become one space, as `upsert_place` does.
    static func singleSpaced(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `text` in lowercase when it has the shape the column insists on, else
    /// nothing: a city or a kind the server would refuse is left out, and the
    /// visit still goes up.
    static func word(_ text: String?, separator: Character) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), (2...40).contains(text.utf8.count),
              text.first?.isASCIILowercaseLetter == true,
              text.allSatisfy({ $0.isASCIILowercaseLetter || $0 == separator }) else { return nil }
        return text
    }
}

private extension Character {
    var isASCIILowercaseLetter: Bool { ("a"..."z").contains(self) }
}

// MARK: - What the phone sends

extension SupabaseRows {
    /// A row of `profiles`, upserted on `id`. The picture's path is left
    /// alone: there is no key for it here. Without the two times there is no
    /// key for them either, and the row can only be an update.
    public struct ProfileWrite: Encodable, Hashable, Sendable {
        public var id: String
        public var handle: String
        public var displayName: String
        /// No key when the draft says nothing about it.
        public var about: String?
        public var adultConfirmedAt: String?
        public var consentAt: String?

        public init(_ draft: ProfileDraft, userID: SocialProfile.ID) {
            id = userID.rawValue.lowercased()
            handle = draft.handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            displayName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            about = draft.about.map(SupabaseRows.singleSpaced)
            adultConfirmedAt = draft.adultConfirmedAt.map(SupabaseRows.text)
            consentAt = draft.consentAt.map(SupabaseRows.text)
        }

        private enum CodingKeys: String, CodingKey {
            case id, handle, about
            case displayName = "display_name"
            case adultConfirmedAt = "adult_confirmed_at"
            case consentAt = "consent_at"
        }
    }

    /// An update of the picture alone. `null` takes it away.
    public struct AvatarWrite: Encodable, Hashable, Sendable {
        public var avatarPath: String?

        public init(_ path: String?) { avatarPath = path }

        private enum CodingKeys: String, CodingKey {
            case avatarPath = "avatar_path"
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(avatarPath, forKey: .avatarPath)
        }
    }

    /// An update of whether a search finds the user, and of nothing else.
    public struct FindableWrite: Encodable, Hashable, Sendable {
        public var findable: Bool

        public init(_ isFindable: Bool) { findable = isFindable }
    }

    /// The argument of `handle_status`.
    public struct WantedHandle: Encodable, Hashable, Sendable {
        public var wanted: String

        public init(_ handle: String) { wanted = handle.lowercased() }
    }

    /// The arguments of `upsert_place`. All seven are always there, `null`
    /// included: the function has no default for the provider's identifier.
    ///
    /// A starter place goes as its identifier alone and an Apple place as its
    /// identifier and city, whatever else the reference holds: the server
    /// refuses a name, a coordinate or a kind with either, and Apple's must
    /// not be sent at all. Only a place the user added has all of them.
    public struct PlaceArguments: Encodable, Hashable, Sendable {
        public var provider: String
        public var providerPlaceID: String?
        public var name: String?
        public var latitude: Double?
        public var longitude: Double?
        public var city: String?
        public var category: String?

        public init(_ reference: PlaceReference) {
            provider = reference.provider.rawValue
            switch reference.provider {
            case .seed:
                providerPlaceID = reference.providerPlaceID
            case .apple:
                providerPlaceID = reference.providerPlaceID
                city = SupabaseRows.word(reference.city, separator: " ")
            case .manual:
                name = SupabaseRows.placeName(reference.name, to: PlaceReference.nameLimit)
                latitude = reference.coordinate?.latitude
                longitude = reference.coordinate?.longitude
                city = SupabaseRows.word(reference.city, separator: " ")
                category = SupabaseRows.word(reference.category, separator: "_")
            }
        }

        private enum CodingKeys: String, CodingKey {
            case provider = "p_provider"
            case providerPlaceID = "p_provider_place_id"
            case name = "p_name"
            case latitude = "p_lat"
            case longitude = "p_lng"
            case city = "p_city"
            case category = "p_category"
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(provider, forKey: .provider)
            try container.encode(providerPlaceID, forKey: .providerPlaceID)
            try container.encode(name, forKey: .name)
            try container.encode(latitude, forKey: .latitude)
            try container.encode(longitude, forKey: .longitude)
            try container.encode(city, forKey: .city)
            try container.encode(category, forKey: .category)
        }
    }

    /// The arguments of `save_visit`: a visit whole, and which friends it is
    /// for. A function and not a write to the table, because nobody may read
    /// who a visit is for, and an upsert would have to.
    ///
    /// Sharing a visit again after it was taken back brings the same row to
    /// life. Whose it is, the server knows from the session. It sets `visible_at`, `updated_at`,
    /// `hidden_at` and its own record of when it first had the visit and its
    /// photo; the phone has no key for them.
    ///
    /// `lat`, `lng` and `place_label` are always sent, as `null` when there is
    /// nothing, so taking a label away takes it away on the server. They are
    /// the user's own (where their photo was taken, a name they typed) and are
    /// kept only at an Apple place.
    public struct VisitWrite: Encodable, Hashable, Sendable {
        public var id: String
        public var placeID: String
        public var visitedAt: String
        /// `null` when there is nothing to say.
        public var note: String?
        public var photoPath: String
        public var thumbPath: String
        public var latitude: Double?
        public var longitude: Double?
        public var placeLabel: String?
        public var audience: String
        /// Which version of who sees it the phone knows, and whether the user
        /// chose there to share it again or with more people. A phone that
        /// knows an older one and has no choice to tell can't widen anything.
        public var revision: Int?
        public var isAgain: Bool

        public init(_ upload: VisitUpload, placeID: SharedPlace.ID, revision: Int? = nil, again: Bool = false) {
            self.revision = revision
            isAgain = again
            id = upload.id.rawValue.lowercased()
            audience = upload.audience.rawValue
            self.placeID = placeID.rawValue.lowercased()
            visitedAt = SupabaseRows.text(upload.visitedAt)
            let line = upload.note.trimmingCharacters(in: .whitespacesAndNewlines)
            note = line.isEmpty ? nil : line
            photoPath = upload.photoPath
            thumbPath = upload.thumbPath
            if upload.place.provider == .apple {
                if let coordinate = upload.coordinate, (-90...90).contains(coordinate.latitude), (-180...180).contains(coordinate.longitude) {
                    latitude = coordinate.latitude
                    longitude = coordinate.longitude
                }
                placeLabel = SupabaseRows.placeName(upload.placeLabel, to: VisitUpload.labelLimit)
            }
        }

        private enum Arguments: String, CodingKey {
            case visit = "p_visit"
            case audience = "p_audience"
            case revision = "p_revision"
            case isAgain = "p_again"
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case placeID = "place_id"
            case visitedAt = "visited_at"
            case note
            case photoPath = "photo_path"
            case thumbPath = "thumb_path"
            case latitude = "lat"
            case longitude = "lng"
            case placeLabel = "place_label"
        }

        public func encode(to encoder: any Encoder) throws {
            var arguments = encoder.container(keyedBy: Arguments.self)
            try arguments.encode(audience, forKey: .audience)
            try arguments.encode(revision, forKey: .revision)
            try arguments.encode(isAgain, forKey: .isAgain)
            var container = arguments.nestedContainer(keyedBy: CodingKeys.self, forKey: .visit)
            try container.encode(id, forKey: .id)
            try container.encode(placeID, forKey: .placeID)
            try container.encode(visitedAt, forKey: .visitedAt)
            try container.encode(note, forKey: .note)
            try container.encode(photoPath, forKey: .photoPath)
            try container.encode(thumbPath, forKey: .thumbPath)
            try container.encode(latitude, forKey: .latitude)
            try container.encode(longitude, forKey: .longitude)
            try container.encode(placeLabel, forKey: .placeLabel)
        }
    }

    /// A tombstone: an update of the one row with this `id` and `user_id`,
    /// setting `deleted_at`. A visit the server never had matches no row, so
    /// nothing happens, and no place is made for it. The server puts its own
    /// time in and blanks the row: place, note, paths, spot and label.
    public struct VisitRemoval: Encodable, Hashable, Sendable {
        /// Which row. A filter, not part of what is sent.
        public var id: String
        public var userID: String
        public var deletedAt: String

        public init(_ upload: VisitUpload, userID: SocialProfile.ID, at date: Date) {
            id = upload.id.rawValue.lowercased()
            self.userID = userID.rawValue.lowercased()
            deletedAt = SupabaseRows.text(date)
        }

        private enum CodingKeys: String, CodingKey {
            case deletedAt = "deleted_at"
        }
    }

    /// A row of `reactions`. Inserted with "ignore duplicates", so a paw given
    /// twice is one paw; taken back by deleting the row with these three.
    public struct ReactionWrite: Encodable, Hashable, Sendable {
        public var visitID: String
        public var userID: String
        public var kind: String

        public init(_ change: ReactionChange, userID: SocialProfile.ID) {
            visitID = change.visitID.rawValue.lowercased()
            self.userID = userID.rawValue.lowercased()
            kind = change.kind.rawValue
        }

        private enum CodingKeys: String, CodingKey {
            case visitID = "visit_id"
            case userID = "user_id"
            case kind
        }
    }

    /// A row of `push_tokens`, upserted on the user and the install.
    public struct PushTokenWrite: Encodable, Hashable, Sendable {
        public var userID: String
        public var deviceID: String
        public var token: String
        public var environment: String

        public init(_ registration: PushRegistration, userID: SocialProfile.ID) {
            self.userID = userID.rawValue.lowercased()
            deviceID = registration.deviceID
            token = registration.token.lowercased()
            environment = registration.environment.rawValue
        }

        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case deviceID = "device_id"
            case token = "apns_token"
            case environment
        }
    }

    /// A row of `notice_choices`, upserted on the user.
    public struct NoticeWrite: Encodable, Hashable, Sendable {
        public var userID: String
        public var off: [String]
        public var bells: [String]
        /// No key without it, and the server's list stays as it is.
        public var silent: [String]?
        public var quietFrom: Int
        public var quietTo: Int
        public var timeZone: String

        public init(_ choices: PushChoices, silent: [SocialProfile.ID]?, userID: SocialProfile.ID) {
            self.userID = userID.rawValue.lowercased()
            off = choices.off.map(\.rawValue).sorted()
            bells = choices.bells.map { $0.rawValue.lowercased() }.sorted().prefix(1000).map(\.self)
            self.silent = silent.map { $0.map { $0.rawValue.lowercased() }.sorted().prefix(1000).map(\.self) }
            quietFrom = choices.quietFrom
            quietTo = choices.quietTo
            timeZone = choices.timeZone
        }

        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case off, bells, silent
            case quietFrom = "quiet_from"
            case quietTo = "quiet_to"
            case timeZone = "time_zone"
        }
    }

    /// The arguments of `set_close_friend`.
    public struct CloseArguments: Encodable, Hashable, Sendable {
        public var friend: String
        public var isClose: Bool

        public init(_ id: SocialProfile.ID, _ isClose: Bool) {
            friend = id.rawValue.lowercased()
            self.isClose = isClose
        }

        private enum CodingKeys: String, CodingKey {
            case friend = "p_friend"
            case isClose = "p_is_close"
        }
    }

    /// The argument of `find_profiles`.
    public struct HandlePrefix: Encodable, Hashable, Sendable {
        public var handlePrefix: String

        public init(_ handlePrefix: String) {
            self.handlePrefix = handlePrefix
        }

        private enum CodingKeys: String, CodingKey {
            case handlePrefix = "handle_prefix"
        }
    }

    /// The argument of `invited_profile`: a whole handle.
    public struct InvitedHandle: Encodable, Hashable, Sendable {
        public var handle: String

        public init(_ handle: String) { self.handle = handle.lowercased() }

        private enum CodingKeys: String, CodingKey {
            case handle = "p_handle"
        }
    }

    /// The argument of `request_friend`, `block_user` and `unblock_user`.
    public struct Target: Encodable, Hashable, Sendable {
        public var target: String

        public init(_ id: SocialProfile.ID) {
            target = id.rawValue.lowercased()
        }
    }

    /// The argument of `accept_friend` and `remove_friend`.
    public struct Other: Encodable, Hashable, Sendable {
        public var other: String

        public init(_ id: SocialProfile.ID) {
            other = id.rawValue.lowercased()
        }
    }

    /// The arguments of `report`.
    public struct ReportArguments: Encodable, Hashable, Sendable {
        public var targetType: String
        public var targetID: String
        public var reason: String

        public init(_ report: SocialReport) {
            targetType = report.targetType.rawValue
            targetID = report.targetID.lowercased()
            reason = report.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private enum CodingKeys: String, CodingKey {
            case targetType = "target_type"
            case targetID = "target_id"
            case reason
        }
    }

    /// The argument of `agree`.
    public struct AgreeArguments: Encodable, Hashable, Sendable {
        public var version: Int

        public init(_ version: Int) { self.version = version }

        private enum CodingKeys: String, CodingKey { case version = "p_version" }
    }

    /// The arguments of `changes_since`. The cursor is the server's own text,
    /// microseconds and all; without one the key is left out and the server
    /// reads from the start.
    public struct ChangesArguments: Encodable, Hashable, Sendable {
        public var cursor: SocialCursor?
        public var limit: Int

        public init(after cursor: SocialCursor?, limit: Int) {
            self.cursor = cursor
            self.limit = min(max(limit, 1), 500)
        }

        private enum CodingKeys: String, CodingKey {
            case cursor = "p_cursor"
            case limit = "p_limit"
        }
    }

    /// The body for `apple-token`: the one-time code from Sign in with Apple,
    /// so the account can be revoked at Apple when it is deleted.
    public struct AppleTokenBody: Encodable, Hashable, Sendable {
        public var authorizationCode: String

        public init(authorizationCode: String) {
            self.authorizationCode = authorizationCode
        }

        private enum CodingKeys: String, CodingKey {
            case authorizationCode = "authorization_code"
        }
    }

    /// The body for `delete-account`, which does nothing without this word.
    public struct DeleteAccountBody: Encodable, Hashable, Sendable {
        public var confirm = "delete"

        public init() {}
    }
}

// MARK: - What the phone reads

extension SupabaseRows {
    /// A row of `profiles`, of `find_profiles`, or a profile inside a page of changes.
    struct ProfileRow: Decodable {
        var id: String
        var handle: String
        var displayName: String
        var avatarPath: String?
        var about: String?

        var profile: SocialProfile {
            SocialProfile(id: .init(id), handle: handle, displayName: displayName, avatarPath: avatarPath, about: about ?? "")
        }

        private enum CodingKeys: String, CodingKey {
            case id, handle, about
            case displayName = "display_name"
            case avatarPath = "avatar_path"
        }
    }

    /// A row of `blocked_profiles()`.
    struct BlockedRow: Decodable {
        var id: String
        var handle: String
        var displayName: String
        var blockedAt: Timestamp

        var blocked: BlockedProfile {
            BlockedProfile(id: .init(id), handle: handle, displayName: displayName, blockedAt: blockedAt.date)
        }

        private enum CodingKeys: String, CodingKey {
            case id, handle
            case displayName = "display_name"
            case blockedAt = "blocked_at"
        }
    }

    struct ReactionRow: Decodable {
        var userID: String
        var kind: String
        var createdAt: Timestamp

        /// A kind this version doesn't know isn't shown.
        var reaction: Reaction? {
            Reaction.Kind(rawValue: kind).map { Reaction(userID: .init(userID), kind: $0, createdAt: createdAt.date) }
        }

        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case kind
            case createdAt = "created_at"
        }
    }

    struct VisitRow: Decodable {
        var id: String
        var userID: String
        var placeID: String
        var visitedAt: Timestamp
        var visibleAt: Timestamp
        var note: String?
        var photoPath: String?
        var thumbPath: String?
        var latitude: Double?
        var longitude: Double?
        var placeLabel: String?
        var updatedAt: Timestamp
        var hidden: Bool
        /// Only of the user's own visits.
        var audience: String?
        /// As the audience. A server from before it had one doesn't say.
        var revision: Int?
        var reactions: [ReactionRow]

        var visit: SharedVisit {
            SharedVisit(
                id: .init(id), userID: .init(userID), placeID: .init(placeID), visitedAt: visitedAt.date, visibleAt: visibleAt.date,
                note: note, photoPath: photoPath, thumbPath: thumbPath,
                coordinate: latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } },
                placeLabel: placeLabel, updatedAt: updatedAt.date, isHidden: hidden,
                // A word this version doesn't know is the narrower one.
                audience: audience.map { SharedVisit.Audience(rawValue: $0) ?? .close }, revision: revision,
                reactions: reactions.compactMap(\.reaction)
            )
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
            case hidden, audience, revision, reactions
        }
    }

    struct PlaceRow: Decodable {
        var id: String
        var provider: String
        var providerPlaceID: String?
        /// Not there for an Apple place: the server holds its identifier only.
        var name: String?
        var latitude: Double?
        var longitude: Double?
        var city: String?
        var category: String?

        /// A place from somewhere this version doesn't know is still a place,
        /// kept under its name alone.
        var place: SharedPlace {
            let known = PlaceReference.Provider(rawValue: provider)
            return SharedPlace(
                id: .init(id),
                reference: PlaceReference(
                    provider: known ?? .manual, providerPlaceID: known == nil ? nil : providerPlaceID, name: name,
                    coordinate: latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } },
                    city: city, category: category
                )
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id, provider
            case providerPlaceID = "provider_place_id"
            case name
            case latitude = "lat"
            case longitude = "lng"
            case city, category
        }
    }

    struct FriendshipRow: Decodable {
        var userID: String
        var status: String
        var requestedByMe: Bool
        var createdAt: Timestamp
        var acceptedAt: Timestamp?

        /// A state this version doesn't know gives nothing, as pending does.
        var friendship: Friendship? {
            Friendship.Status(rawValue: status).map {
                Friendship(userID: .init(userID), status: $0, isRequestedByMe: requestedByMe, createdAt: createdAt.date, acceptedAt: acceptedAt?.date)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case status
            case requestedByMe = "requested_by_me"
            case createdAt = "created_at"
            case acceptedAt = "accepted_at"
        }
    }

    struct TombstoneRow: Decodable {
        var id: String
        var revision: Int?
    }

    /// The answer of `changes_since`.
    struct ChangesPage: Decodable {
        var visits: [VisitRow]
        var tombstones: [TombstoneRow]
        var places: [PlaceRow]
        var profiles: [ProfileRow]
        var friendships: [FriendshipRow]
        var closeFriends: [String]?
        var suspended: Bool?
        var nextCursor: SocialCursor?
        var hasMore: Bool
        var serverTime: Timestamp

        var changes: SocialChanges {
            SocialChanges(
                visits: visits.map(\.visit), tombstones: tombstones.map { .init(id: .init($0.id), revision: $0.revision) }, places: places.map(\.place),
                profiles: profiles.map(\.profile), friendships: friendships.compactMap(\.friendship),
                closeFriends: (closeFriends ?? []).map { SocialProfile.ID($0) }, isSuspended: suspended ?? false, nextCursor: nextCursor,
                hasMore: hasMore, serverTime: serverTime.date
            )
        }

        private enum CodingKeys: String, CodingKey {
            case visits, tombstones, places, profiles, friendships, suspended
            case closeFriends = "close_friends"
            case nextCursor = "next_cursor"
            case hasMore = "has_more"
            case serverTime = "server_time"
        }
    }

    /// Rows of `profiles`, `find_profiles` or `invited_profile`.
    public static func profiles(from data: Data) throws -> [SocialProfile] {
        try JSONDecoder().decode([ProfileRow].self, from: data).map(\.profile)
    }

    /// The user's own row, as the session it stands for.
    public static func session(from data: Data, userID: SocialProfile.ID) throws -> SocialSession {
        struct Own: Decodable {
            var handle: String
            var display_name: String
            var created_at: Timestamp?
            var findable: Bool?
            var consent_version: Int?
        }
        let own = try JSONDecoder().decode([Own].self, from: data).first
        return SocialSession(
            userID: userID, handle: own?.handle, displayName: own?.display_name, joinedAt: own?.created_at?.date, isFindable: own?.findable,
            consentVersion: own?.consent_version
        )
    }

    /// The answer of `handle_status`. A word this version doesn't know is no.
    public static func handleStatus(from data: Data) throws -> HandleStatus {
        HandleStatus(rawValue: try JSONDecoder().decode(String.self, from: data)) ?? .notAllowed
    }

    /// The answer of `blocked_profiles`.
    public static func blocked(from data: Data) throws -> [BlockedProfile] {
        try JSONDecoder().decode([BlockedRow].self, from: data).map(\.blocked)
    }

    /// The answer of `changes_since`.
    public static func changes(from data: Data) throws -> SocialChanges {
        try JSONDecoder().decode(ChangesPage.self, from: data).changes
    }

    /// The answer of `upsert_place`: the place's identifier.
    public static func placeID(from data: Data) throws -> SharedPlace.ID {
        let text = try JSONDecoder().decode(String.self, from: data).lowercased()
        guard SocialPaths.isLowercaseUUID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not an identifier."))
        }
        return .init(text)
    }

    /// The answer of `save_visit`: `SharedVisit.revision` afterwards. `nil` from
    /// a server that doesn't say, where the visit was saved all the same.
    public static func revision(from data: Data) -> Int? {
        try? JSONDecoder().decode(Int.self, from: data)
    }

    /// The answer of `delete-account`: whether Apple was told as well. The
    /// account is gone whatever it says, so an answer nobody can read is no error.
    public static func appleOutcome(from data: Data) -> AppleOutcome {
        struct Answer: Decodable { var apple: String? }
        return AppleOutcome(word: (try? JSONDecoder().decode(Answer.self, from: data))?.apple)
    }

    /// A failure of `delete-account`. Its own word says that it stopped half way;
    /// without that the answer may have been lost on the way back.
    public static func deletionFailure(status: Int, data: Data) -> SocialError {
        struct Answer: Decodable { var error: String? }
        let word = (try? JSONDecoder().decode(Answer.self, from: data))?.error
        return word == "delete_failed" ? .halfDeleted : SupabaseFailure.status(status)
    }

    /// The answer of `request_friend`.
    public static func friendStatus(from data: Data) throws -> Friendship.Status {
        try JSONDecoder().decode(Friendship.Status.self, from: data)
    }

    /// The answer of `remove_friend`: whether there was anything to remove.
    public static func removed(from data: Data) throws -> Bool {
        try JSONDecoder().decode(Bool.self, from: data)
    }
}

// MARK: - Sign in with Apple

extension AppleCredential {
    /// Whether Apple put an email address into the identity token. It does
    /// that only for someone who once agreed to share it with this app, which
    /// Daijin never asks. The server would keep the address, so such a token
    /// is not passed on.
    public var identityTokenCarriesEmail: Bool {
        let parts = identityToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        var payload = String(parts[1]).replacing("-", with: "+").replacing("_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return (claims["email"] as? String)?.isEmpty == false
    }
}

// MARK: - What went wrong

/// Turns what the server answered into the few things the app can do
/// something about. Only codes, status numbers and the one word a function of
/// the server gives as its reason come in here, and none goes further, so
/// nothing it said can reach a screen or a log.
public enum SupabaseFailure {
    /// A failed table read or write, or function call, by the `code` in the
    /// answer: Postgres's own five characters, or PostgREST's `PGRST…`.
    ///
    /// - Parameter message: The reason beside it, which tells the limits apart.
    public static func database(code: String?, message: String? = nil) -> SocialError {
        // Known by its word alone: the code is that of any refusal by a function.
        if message?.contains("visit_changed") == true { return .visitChanged }
        guard let code, !code.isEmpty else { return .offline }
        switch code {
        // not_signed_in, and a session the server no longer takes.
        case "28000", "PGRST301", "PGRST302", "PGRST303": return .signedOut
        // profile_not_found, request_not_found, target_not_found; no such row.
        case "P0002", "PGRST116": return .notFound
        // A handle someone has.
        case "23505": return .conflict
        // Two writers at once: the same thing again will do.
        case "40001", "40P01": return .offline
        // Not now: too_many_today, or a wait that is said by its name.
        case "54000":
            return switch message {
            case "asked_recently": .askedRecently
            case "handle_changed_recently": .refused
            default: .tooMany
            }
        default: break
        }
        // The database or the gateway is away, busy or mid-restart.
        if ["08", "53", "57", "58", "XX"].contains(String(code.prefix(2))) || code.hasPrefix("PGRST0") { return .offline }
        // A rule, a check or a word list said no (42501, 23514, 22023 and the rest).
        return .refused
    }

    /// A paw that couldn't be given. The only rule a paw can break is that
    /// the visit must be one this user can read and that is still there.
    public static func paw(code: String?) -> SocialError {
        code == "42501" ? .notFound : database(code: code)
    }

    /// A visit that wasn't taken.
    public static func visit(code: String?, message: String? = nil) -> SocialError { database(code: code, message: message) }

    /// An answer that carried nothing but its HTTP status.
    public static func status(_ status: Int) -> SocialError {
        switch status {
        case 401: .signedOut
        case 404: .notFound
        case 409: .conflict
        case 408, 425, 429: .offline
        case 500...: .offline
        case 400..<500: .refused
        default: .offline
        }
    }

    /// A failed upload, download or removal. Storage answers with a status
    /// written as text and a short word.
    public static func storage(status: String?, word: String?) -> SocialError {
        switch word?.lowercased() {
        case "duplicate": return .conflict
        case "not_found": return .notFound
        default: break
        }
        guard let status, let number = Int(status) else { return .offline }
        return self.status(number)
    }

    /// A failed sign-in or session refresh, by the auth server's code word.
    ///
    /// - Parameter signingIn: During sign-in a bad token is a refusal; with a
    ///   session it means the session is over.
    public static func auth(code: String?, status: Int, signingIn: Bool) -> SocialError {
        if status >= 500 || [408, 425, 429].contains(status) { return .offline }
        if ["over_request_rate_limit", "request_timeout"].contains(code) { return .offline }
        if signingIn { return .refused }
        let ended = [
            "session_not_found", "session_expired", "refresh_token_not_found", "refresh_token_already_used", "user_not_found",
            "user_banned", "bad_jwt", "invalid_jwt", "no_authorization",
        ]
        if let code, ended.contains(code) { return .signedOut }
        return [400, 401, 403, 404].contains(status) ? .signedOut : .refused
    }
}
