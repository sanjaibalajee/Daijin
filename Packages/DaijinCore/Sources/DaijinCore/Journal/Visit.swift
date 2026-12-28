import Foundation
import GRDB

/// The one photo of a visit: where its two files are, and facts about them.
/// The picture itself is a file beside the journal, never a row in it.
public struct Moment: Hashable, Codable, Sendable {
    public enum Lens: String, Codable, Sendable {
        case back
        case front
    }

    /// A demo photo ships inside the app under a name that starts like this.
    public static let samplePrefix = "sample-"

    /// The 2048-pixel photo.
    public var fileName: String
    /// The 400-pixel thumbnail.
    public var thumbName: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var byteCount: Int
    /// Of the photo file, so a damaged or swapped file can be told.
    public var sha256: String
    public var takenAt: Date
    public var lens: Lens
    /// Where the shutter was pressed, if location was allowed.
    public var coordinate: Coordinate?
    /// Metres the fix may be off by.
    public var accuracy: Double?

    public var isSample: Bool { fileName.hasPrefix(Self.samplePrefix) }

    public init(
        fileName: String,
        thumbName: String,
        pixelWidth: Int,
        pixelHeight: Int,
        byteCount: Int,
        sha256: String,
        takenAt: Date,
        lens: Lens = .back,
        coordinate: Coordinate? = nil,
        accuracy: Double? = nil
    ) {
        self.fileName = fileName
        self.thumbName = thumbName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.sha256 = sha256
        self.takenAt = takenAt
        self.lens = lens
        self.coordinate = coordinate
        self.accuracy = accuracy
    }
}

/// One place, one time, at most one photo and one line of what you had. What it
/// cost is not here and never will be: that stays in the ledger.
public struct Visit: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<Visit>

    /// How the visit came about.
    public enum Origin: String, Codable, Sendable {
        /// The user took a photo there.
        case photo
        /// A payment at a known place, taken in by itself.
        case payment
        /// The user said they were there, with neither a photo nor a payment.
        case manual
    }

    public enum Audience: String, Codable, Sendable, CaseIterable {
        case friends
        /// Only the friends on the user's own list.
        case closeFriends
        case onlyMe

        /// How many it reaches, to tell which of two is the more private.
        var reach: Int {
            switch self {
            case .friends: 2
            case .closeFriends: 1
            case .onlyMe: 0
            }
        }
    }

    /// How the visit came by its payment, where that is not plain evidence
    /// such as the tap it was photographed after.
    public enum Pairing: String, Codable, Sendable {
        /// `JournalKeeper` tied it by the shop or by the clock. Checked again on
        /// every run and taken back when it no longer holds.
        case keeper
        /// No longer the keeper's to decide: the user said which payment it
        /// was, or that there is none.
        case settled
    }

    /// How a visit made from a payment alone got its place.
    public enum Placing: String, Codable, Sendable {
        /// The shop goes by a starter place's name, and the user was in its city.
        case name
        /// The user had said which place that shop is.
        case shop
        /// The tap's own location was there, or the user said so for this visit.
        case sure
    }

    public let id: ID
    /// `nil` until the place is known.
    public var placeID: Place.ID?
    public var startedAt: Date
    /// What you had.
    public var note: String
    public var origin: Origin
    public var audience: Audience
    /// The user set `audience`. Otherwise it follows the kind of place.
    public var isAudienceChosen: Bool
    /// When the user said, for this one visit, who sees it. `nil` when it
    /// follows the kind of place or a default of theirs.
    public var audienceChosenAt: Date?
    public var moment: Moment?
    /// `nil` while the payment behind it is evidence's or the keeper's to find.
    public internal(set) var pairing: Pairing?
    /// `nil` for every other visit, and for one from before this was kept,
    /// whose place `JournalKeeper` leaves as it is.
    public internal(set) var placing: Placing?
    public var createdAt: Date
    public var updatedAt: Date
    /// Deleted visits stay as a row, so their files can be swept and the delete
    /// undone.
    public var deletedAt: Date?
    /// Seconds from Greenwich of the clock where the visit was. `nil` for a
    /// visit from before this was kept, which is read by the iPhone's own.
    public var utcOffset: Int?

    public var isDeleted: Bool { deletedAt != nil }

    /// The identifier of the visit `JournalKeeper` makes from a payment alone.
    static func adopted(from entryID: LedgerEntry.ID) -> ID { ID(adoptedPrefix + entryID.rawValue) }
    private static let adoptedPrefix = "pay."

    /// Made by `JournalKeeper` from a payment alone, not by the user.
    var isAdopted: Bool { origin == .payment && id.rawValue.hasPrefix(Self.adoptedPrefix) }

    /// The entry an adopted visit was named after.
    var adoptedEntryID: LedgerEntry.ID? {
        isAdopted ? LedgerEntry.ID(String(id.rawValue.dropFirst(Self.adoptedPrefix.count))) : nil
    }

    /// A row that stands for a payment and nothing else: no photo of its own.
    var isBare: Bool { origin == .payment && moment == nil }

    /// Nothing on it is the user's: no photo, no note, no choice of who sees it
    /// or of its payment, and no change since it was made. Only such a visit is
    /// the keeper's to take away again.
    var isUntouched: Bool {
        moment == nil && note.isEmpty && !isAudienceChosen && pairing == nil && updatedAt == createdAt
    }

    /// Added by hand, with nothing on it since but a payment `JournalKeeper`
    /// found by itself. Adding it can still be undone without losing a thing.
    var canGoAsAdded: Bool {
        origin == .manual && !isDeleted && moment == nil && note.isEmpty && !isAudienceChosen && pairing != .settled && updatedAt == createdAt
    }

    public init(
        id: ID = .make(),
        placeID: Place.ID?,
        startedAt: Date,
        note: String = "",
        origin: Origin,
        audience: Audience,
        isAudienceChosen: Bool = false,
        moment: Moment? = nil,
        createdAt: Date,
        utcOffset: Int? = nil
    ) {
        self.id = id
        self.placeID = placeID
        self.startedAt = startedAt
        self.note = note
        self.origin = origin
        self.audience = audience
        self.isAudienceChosen = isAudienceChosen
        self.moment = moment
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.utcOffset = utcOffset
    }

    /// Friends for a place that shares by default: a café, a restaurant, a
    /// bakery or a dessert place. Any other kind, and a visit whose place isn't
    /// known yet, stays with the user.
    public static func defaultAudience(at category: PlaceCategory?) -> Audience {
        category?.sharesByDefault == true ? .friends : .onlyMe
    }
}

extension Visit: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "visit"

    public init(row: Row) throws {
        id = row["id"]
        placeID = row["placeID"]
        startedAt = row["startedAt"]
        note = row["note"]
        // One added by hand is a mark beside "photo", as close friends are beside "Only me".
        let isByHand: Bool = row["byHand"] ?? false
        origin = isByHand ? .manual : Origin(rawValue: row["origin"]) ?? .photo
        // Close friends are a mark beside "Only me", so that whatever reads
        // the first column alone never takes such a visit for everybody's.
        let isForClose: Bool = row["forCloseFriends"] ?? false
        audience = isForClose ? .closeFriends : Audience(rawValue: row["audience"]) ?? .onlyMe
        isAudienceChosen = row["audienceChosen"]
        audienceChosenAt = row["audienceChosenAt"]
        pairing = (row["pairing"] as String?).flatMap(Pairing.init(rawValue:))
        placing = (row["placing"] as String?).flatMap(Placing.init(rawValue:))
        createdAt = row["createdAt"]
        updatedAt = row["updatedAt"]
        deletedAt = row["deletedAt"]
        utcOffset = row["utcOffset"]
        if let fileName: String = row["fileName"] {
            let latitude: Double? = row["photoLatitude"], longitude: Double? = row["photoLongitude"]
            moment = Moment(
                fileName: fileName,
                thumbName: row["thumbName"] ?? fileName,
                pixelWidth: row["pixelWidth"] ?? 0,
                pixelHeight: row["pixelHeight"] ?? 0,
                byteCount: row["byteCount"] ?? 0,
                sha256: row["sha256"] ?? "",
                takenAt: row["takenAt"] ?? startedAt,
                lens: (row["lens"] as String?).flatMap(Moment.Lens.init(rawValue:)) ?? .back,
                coordinate: latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } },
                accuracy: row["photoAccuracy"]
            )
        } else {
            moment = nil
        }
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["placeID"] = placeID
        container["startedAt"] = startedAt
        container["note"] = note
        container["origin"] = origin == .payment ? Origin.payment.rawValue : Origin.photo.rawValue
        container["byHand"] = origin == .manual
        container["audience"] = audience == .friends ? Audience.friends.rawValue : Audience.onlyMe.rawValue
        container["forCloseFriends"] = audience == .closeFriends
        container["audienceChosen"] = isAudienceChosen
        container["audienceChosenAt"] = audienceChosenAt
        container["pairing"] = pairing?.rawValue
        container["placing"] = placing?.rawValue
        container["fileName"] = moment?.fileName
        container["thumbName"] = moment?.thumbName
        container["pixelWidth"] = moment?.pixelWidth
        container["pixelHeight"] = moment?.pixelHeight
        container["byteCount"] = moment?.byteCount
        container["sha256"] = moment?.sha256
        container["takenAt"] = moment?.takenAt
        container["lens"] = moment?.lens.rawValue
        container["photoLatitude"] = moment?.coordinate?.latitude
        container["photoLongitude"] = moment?.coordinate?.longitude
        container["photoAccuracy"] = moment?.accuracy
        container["createdAt"] = createdAt
        container["updatedAt"] = updatedAt
        container["deletedAt"] = deletedAt
        container["utcOffset"] = utcOffset
    }
}
