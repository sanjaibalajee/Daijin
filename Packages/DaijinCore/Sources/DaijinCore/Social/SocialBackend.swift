import CryptoKit
import Foundation

/// What can go wrong with the server, split by what can be done about it.
/// There is deliberately no text in here: nothing the server or the network
/// said is carried around, shown or logged.
public enum SocialError: Error, Hashable, Sendable {
    /// No connection, or the server is briefly away. Trying later helps.
    case offline
    /// The session is gone. Signing in again fixes it.
    case signedOut
    /// The server won't take this: a word that isn't allowed, a time in the
    /// future, a missing profile. Trying again unchanged won't help.
    case refused
    /// The person, request, visit or file isn't there, or isn't this user's to see.
    case notFound
    /// Already there: a handle someone has, a file under that path.
    case conflict
    /// As much of this as one day takes. The same goes through tomorrow.
    case tooMany
    /// This person was asked to be a friend not long ago. They can be asked again after a week.
    case askedRecently
    /// The visit was taken back, or is for close friends now, and this phone
    /// hadn't heard of it. Nothing was changed: it has to read first.
    case visitChanged
    /// The server began to delete the account and couldn't finish. Asking again goes on where it stopped.
    case halfDeleted
}

extension SocialError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .offline: "Daijin couldn’t reach the server. Your journal is unchanged."
        case .signedOut: "Sign in again to see friends."
        case .refused: "That wasn’t accepted. Change it and try again."
        case .notFound: "That’s no longer there."
        case .conflict: "That’s already taken."
        case .tooMany: "That’s all for today. Try again tomorrow."
        case .askedRecently: "You asked them this week. You can ask again in a few days."
        case .visitChanged: "You changed this visit on another iPhone."
        case .halfDeleted: "The server couldn’t finish deleting your account. Try again."
        }
    }
}

/// Whether Apple heard that an account is gone, so that Daijin is no longer
/// under "Sign in with Apple" in the user's settings.
public enum AppleOutcome: String, Codable, Sendable {
    case revoked
    /// Apple's code never reached the server, or it has no key for Apple.
    case noToken = "no_token"
    case notConfigured = "not_configured"
    /// Apple didn't answer, twice.
    case failed
    /// The server said nothing about it.
    case unknown

    /// The user can only take Daijin off that list themselves.
    public var needsUser: Bool { self != .revoked }

    /// A word this version doesn't know is no word.
    public init(word: String?) { self = word.flatMap(AppleOutcome.init(rawValue:)) ?? .unknown }
}

/// The list of what is uploaded, which the user said yes to.
public enum Agreement {
    /// Raised when that list grows. Whoever agreed to an older one is asked again.
    public static let version = 1
}

/// The server, as much of it as the app uses. The app talks to this and never
/// to a network library, so everything about friends runs against
/// `ScriptedSocial` in tests and in the sample ledger.
///
/// Every function throws `SocialError` and nothing else.
public protocol SocialBackend: Sendable {
    // MARK: Session

    /// Who is signed in on this phone, if anyone.
    func session() async throws -> SocialSession?
    /// Signs in with what Sign in with Apple returned. The session has no
    /// handle until `saveProfile` was called once.
    func signIn(with credential: AppleCredential) async throws -> SocialSession
    /// Ends the session. This phone forgets it even when the server can't be
    /// reached.
    func signOut() async throws
    /// Makes the profile, or changes its handle and name. `.conflict` when the
    /// handle is someone else's, `.refused` when a word isn't allowed.
    func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile
    /// Whether this user could take `handle` now.
    func handleStatus(_ handle: String) async throws -> HandleStatus
    /// Points the profile at a picture that is already uploaded, or at none.
    func setAvatar(_ path: String?) async throws -> SocialProfile
    /// Whether people who don't know this user find them by searching. Friends
    /// and an invitation do either way.
    func setFindable(_ isFindable: Bool) async throws
    /// The user said yes to this version of what is uploaded. An older one than
    /// the server has changes nothing.
    func agree(_ version: Int) async throws
    /// Everything the server holds about this user, as JSON under plain names.
    func exportMe() async throws -> Data
    /// Removes the account and everything of it on the server, then signs out.
    func deleteAccount() async throws -> AppleOutcome

    // MARK: Up

    /// Sends one change. The same change again is harmless: a visit is
    /// replaced by itself, a paw given twice is one paw, and a tombstone for a
    /// visit the server never had does nothing. `.tooMany` is past a day's
    /// worth of visits, paws or wants. A visit goes as with `save` when nothing
    /// is known of it: `.visitChanged` when it was taken back meanwhile.
    func push(_ change: SocialChange) async throws
    /// Sends a visit, with what this phone knows of who sees it.
    ///
    /// - Parameters:
    ///   - revision: The newest one this phone has read, `SharedVisit.revision`.
    ///   - again: The user chose on this phone to share it again, or with more
    ///     people. Without either a visit that was taken back, or is for close
    ///     friends, stays that way: `.visitChanged`.
    /// - Returns: Its revision now. `nil` from a server that has none.
    func save(_ visit: VisitUpload, revision: Int?, again: Bool) async throws -> Int?
    /// Puts a JPEG under `path`. A file is never replaced: `.conflict` means
    /// one is already there.
    func uploadPhoto(from file: URL, to path: String) async throws
    /// Removes this user's files. One that is already gone is not an error.
    func removePhotos(at paths: [String]) async throws
    func registerPushToken(_ registration: PushRegistration) async throws
    /// This phone is told nothing more. One that was never registered is not an error.
    func removePushToken(deviceID: String) async throws

    // MARK: Down

    /// One page of what changed after `cursor`; `nil` reads from the start.
    func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges
    /// Writes the photo under `path` to `file`. A file that is there already
    /// has the same picture and stays.
    func fetchPhoto(at path: String, to file: URL) async throws
    /// These are about to be asked for, one by one: a server that signs each
    /// link can sign them all at once. Nothing has to come of it.
    func preparePhotos(at paths: [String]) async

    // MARK: People

    /// Up to twenty people whose handle starts this way, an exact match first.
    /// Fewer than three characters find no one. Whoever doesn't want to be found
    /// is only there for those who are connected to them, and what somebody
    /// says about themselves only for those and at their whole handle.
    func findProfiles(handlePrefix: String) async throws -> [SocialProfile]
    /// The one person with exactly this handle, as an invitation names them,
    /// also when a search doesn't find them.
    func invitedProfile(handle: String) async throws -> SocialProfile?
    /// Asks someone to be a friend. If they had already asked, this accepts.
    /// `.askedRecently` when they said no less than a week ago.
    func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status
    /// Accepts a request the other person sent.
    func acceptFriend(_ id: SocialProfile.ID) async throws
    /// Unfriends, declines, or takes a request back. `false` when there was nothing.
    @discardableResult
    func removeFriend(_ id: SocialProfile.ID) async throws -> Bool
    /// Blocks someone, which also ends the friendship.
    func block(_ id: SocialProfile.ID) async throws
    func unblock(_ id: SocialProfile.ID) async throws
    func blockedProfiles() async throws -> [BlockedProfile]
    /// Puts a friend on the user's own list of close friends, or takes them
    /// off. They are never told. Taking off someone who isn't on it does nothing.
    func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool) async throws
    /// What this user wants to hear of, and when not.
    ///
    /// - Parameter silent: Friends nothing is told of. `nil` leaves the
    ///   server's list alone: only a phone that gets pushes has reason to send it.
    func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?) async throws
    /// Reporting the same thing twice counts once.
    func report(_ report: SocialReport) async throws

    // MARK: Together

    /// Every plan, note, reply and favourite this user may see, whole each time.
    func together() async throws -> Together
    /// Sends one change to them. The same change again is harmless, and taking
    /// away what is already gone is not an error. `.notFound` when the plan,
    /// note, visit or friend isn't there any more, `.refused` for a word that
    /// isn't allowed, `.tooMany` past a day's limit.
    func send(_ change: TogetherChange) async throws
    /// Says that the reader has been there, and returns the words. The writer
    /// is not told.
    func openNote(_ id: LeftNote.ID) async throws -> String
}

extension SocialBackend {
    public func preparePhotos(at paths: [String]) async {}
}

/// Hands over the two JPEGs of a kept photo when the outbox is ready for them.
/// The app owns the pictures and the resizing; the core only moves files.
public protocol SocialPhotoProviding: Sendable {
    /// The photo and its thumbnail as JPEG files of at most 1 MB each.
    /// - Parameters:
    ///   - fileName: The journal's name for the photo file.
    ///   - thumbName: The journal's name for the thumbnail.
    func uploads(forPhoto fileName: String, thumb thumbName: String) async throws -> SocialPhotoFiles
}

public struct SocialPhotoFiles: Hashable, Sendable {
    public var photo: URL
    public var thumb: URL

    public init(photo: URL, thumb: URL) {
        self.photo = photo
        self.thumb = thumb
    }
}

/// Where the app keeps friends' pictures once fetched. The core never looks
/// inside; it says what must go, so a picture doesn't outlive the reason this
/// phone was allowed to have it.
public protocol SocialPhotoCaching: Sendable {
    /// The local file for the picture at this server path, there or not.
    func file(for path: String) -> URL
    /// Removes the local copies of these server paths. One that was never
    /// fetched is not an error.
    func removeCached(paths: [String]) async
    /// Removes every picture kept for friends, and anything made ready for
    /// upload: the session is over, or everything is being erased.
    func removeAllCached() async
}

/// One folder of fetched pictures, each under a name made from its server path.
public struct SocialPhotoFolder: SocialPhotoCaching, Hashable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func file(for path: String) -> URL {
        directory.appending(path: path.replacing("/", with: "_"), directoryHint: .notDirectory)
    }

    public func removeCached(paths: [String]) async {
        for path in paths where !path.isEmpty && !SocialPaths.isSample(path) {
            try? FileManager.default.removeItem(at: file(for: path))
        }
    }

    public func removeAllCached() async {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Identifiers and file paths in the shape the server insists on: lowercase
/// UUIDs, `{user}/{visit}-{random}.jpg` and the same with `-t` for the thumbnail.
public enum SocialPaths {
    /// The largest file the photo bucket takes.
    public static let photoByteLimit = 1_048_576

    /// The server's identifier for a journal visit. The journal's own
    /// identifiers are UUIDs in capitals; anything else gets a UUID worked out
    /// from it, the same one every time.
    public static func remoteID(for visitID: Visit.ID) -> SharedVisit.ID {
        if let uuid = UUID(uuidString: visitID.rawValue) { return .init(uuid.uuidString.lowercased()) }
        return .init(uuid(named: "visit." + visitID.rawValue))
    }

    /// A lowercase UUID that is always the same for the same name.
    public static func uuid(named name: String) -> String {
        var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        func part(_ from: Int, _ length: Int) -> Substring {
            hex.dropFirst(from).prefix(length)
        }
        return "\(part(0, 8))-\(part(8, 4))-\(part(12, 4))-\(part(16, 4))-\(part(20, 12))"
    }

    /// A new identifier for something this phone makes, in the server's shape.
    public static func newID() -> String { UUID().uuidString.lowercased() }

    /// Twelve letters and digits, new for every photo, so a file is never
    /// replaced and a path can't be guessed from the visit.
    public static func randomToken() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<12).map { _ in alphabet.randomElement() ?? "a" })
    }

    /// The same with a mark of the journal's photo behind it, so that any of
    /// the user's phones can tell from a path whether the server has the
    /// picture it has itself. The mark says nothing to anybody else: it is
    /// made from a file name that never leaves the phone.
    static func token(forPhoto fileName: String) -> String { randomToken() + mark(ofPhoto: fileName) }

    static func mark(ofPhoto fileName: String) -> String {
        SHA256.hash(data: Data("photo.\(fileName)".utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// `nil` for a path made before there were marks.
    static func mark(inPath path: String) -> String? {
        path.firstMatch(of: #/-[a-z0-9]{12}([0-9a-f]{12})(?:-t)?\.jpg$/#).map { String($0.output.1) }
    }

    public static func photo(user: SocialProfile.ID, visit: SharedVisit.ID, token: String) -> String {
        "\(user.rawValue)/\(visit.rawValue)-\(token).jpg"
    }

    public static func thumb(user: SocialProfile.ID, visit: SharedVisit.ID, token: String) -> String {
        "\(user.rawValue)/\(visit.rawValue)-\(token)-t.jpg"
    }

    /// The thumbnail that goes with a visit's photo. `nil` for a profile
    /// picture, a sample, and a path that is a thumbnail already.
    public static func thumb(ofPhoto path: String) -> String? {
        guard path.contains("/"), path.hasSuffix(".jpg"), !path.hasSuffix("-t.jpg"), !path.contains("/avatar-") else { return nil }
        return path.dropLast(4) + "-t.jpg"
    }

    /// A profile picture. A new one gets a new name, as photos do.
    public static func avatar(user: SocialProfile.ID, token: String) -> String {
        "\(user.rawValue)/avatar-\(token).jpg"
    }

    /// A picture that ships inside the app, as the pretend friends' are. It is
    /// read from the app, not fetched.
    public static func isSample(_ path: String) -> Bool {
        path.hasPrefix(Moment.samplePrefix)
    }

    static func isLowercaseUUID(_ text: String) -> Bool {
        text.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil
    }

    /// Whether `path` is a photo or thumbnail path of this user's visit.
    static func isPhotoPath(_ path: String, user: SocialProfile.ID, visit: SharedVisit.ID, thumb: Bool) -> Bool {
        let prefix = "\(user.rawValue)/\(visit.rawValue)-"
        let suffix = thumb ? "-t.jpg" : ".jpg"
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return false }
        return path.dropFirst(prefix.count).dropLast(suffix.count).wholeMatch(of: /[A-Za-z0-9]{6,32}/) != nil
    }

    /// A place's name with capitals, accents and punctuation set aside, for
    /// telling whether two people mean the same place.
    static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }
}
