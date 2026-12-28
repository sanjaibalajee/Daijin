import Foundation

/// Why a backup couldn't be made or brought back. In every case what is in
/// Daijin stayed as it was.
public enum BackupError: Error, Equatable, Sendable {
    /// Some other file.
    case notABackup
    /// Made by a Daijin that knows more than this one.
    case newerVersion
    case passwordNeeded
    case wrongPassword
    /// Cut short, or not the bytes that were written.
    case damaged
    /// The sample's own file, or one with something of the sample in it.
    case sample
    /// The sample can't be backed up, and nothing can be brought back into it.
    case notPersonal
    /// A photo changed or went while it was being copied.
    case notWritten
}

extension BackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notABackup: "That file isn’t a Daijin backup."
        case .newerVersion: "This backup was made by a newer Daijin. Update the app, then open it again."
        case .passwordNeeded: "This backup needs its password."
        case .wrongPassword: "That password doesn’t open this backup."
        case .damaged: "This backup is cut short or was changed, so nothing was brought back."
        case .sample: "This backup holds sample data, so nothing was brought back."
        case .notPersonal: "Only your own journal can be backed up."
        case .notWritten: "The backup couldn’t be finished. Try again."
        }
    }
}

/// What is in a backup, for looking at before anything is brought back. Counts
/// and dates only.
public struct BackupContents: Codable, Hashable, Sendable {
    public var kind: LedgerKind
    public var madeAt: Date
    /// Of the Daijin that made it.
    public var appVersion: String
    public var visitCount: Int
    public var placeCount: Int
    public var savedCount: Int
    /// People the user named at a visit.
    public var companionCount: Int
    /// Photos, not counting their thumbnails.
    public var photoCount: Int
    /// Visits whose photo wasn't on the iPhone any more.
    public var missingPhotoCount: Int
    public var firstVisitAt: Date?
    public var lastVisitAt: Date?
    /// Payments, only when the user asked for the money to be in it.
    public var paymentCount: Int?
    /// Photo files in the backup, thumbnails too, so that none can go missing unnoticed.
    var fileCount: Int

    public var hasMoney: Bool { paymentCount != nil }
}

/// How the user left the app: nothing about people, places or money, except
/// the towns they said they live in. Every part is optional, so an older or a
/// newer Daijin can read the ones it knows.
public struct BackupSettings: Codable, Equatable, Sendable {
    /// Reminders that were on, and for when. iOS has to allow them again on another iPhone.
    public struct Reminders: Codable, Equatable, Sendable {
        public struct Pick: Codable, Equatable, Sendable {
            public var hour: Int
            public var minute: Int

            public init(hour: Int, minute: Int) {
                self.hour = hour
                self.minute = minute
            }
        }

        public var weekly: WeeklyNudge?
        public var bill: DueReminder?
        public var pick: Pick?
        public var photo: Bool?

        public init(weekly: WeeklyNudge? = nil, bill: DueReminder? = nil, pick: Pick? = nil, photo: Bool? = nil) {
            self.weekly = weekly
            self.bill = bill
            self.pick = pick
            self.photo = photo
        }
    }

    public var look: String?
    public var hasHaptics: Bool?
    public var notices: NoticeChoices?
    public var audience: AudienceDefaults?
    public var homeTowns: [Town.ID]?
    public var city: String?
    /// The town picked for the map, where it is neither city.
    public var town: Town.ID?
    public var moneyUnit: String?
    public var journalLayout: String?
    public var showsFriendsOnMap: Bool?
    public var isInSpotlight: Bool?
    public var savesData: Bool?
    public var reminders: Reminders?

    public init() {}
}
