import CryptoKit
import Foundation
import GRDB

/// The whole journal in one file, for keeping somewhere else or for a new
/// iPhone.
///
/// Inside are copies of the databases, the settings and the photos, one after
/// another. Photos are read and written a megabyte at a time, so the file can
/// be larger than the iPhone's memory. Making one changes nothing here, and
/// bringing one back changes nothing until the whole file was read and found
/// whole.
public enum Backup {
    public static let fileExtension = "daijinbackup"

    /// What a backup is made of.
    public struct Source: Sendable {
        public var journal: JournalStore
        /// Left out unless the user ticked it: with it the file holds amounts.
        public var ledger: LedgerStore?
        /// The folder the photos are in.
        public var photos: URL
        public var settings: BackupSettings
        public var appVersion: String

        public init(journal: JournalStore, ledger: LedgerStore?, photos: URL, settings: BackupSettings, appVersion: String) {
            self.journal = journal
            self.ledger = ledger
            self.photos = photos
            self.settings = settings
            self.appVersion = appVersion
        }
    }

    /// What to do with the journal that is here already.
    public enum Way: Sendable {
        /// Keeps it and adds what is missing.
        case merge
        /// Removes it first.
        case replace
    }

    /// What bringing one back did.
    public struct Outcome: Hashable, Sendable {
        public var visitCount: Int
        public var paymentCount: Int
        /// Files of visits that were replaced, for the caller to remove now
        /// that nothing names them.
        public var obsoleteFiles: Set<String>

        public init(visitCount: Int, paymentCount: Int, obsoleteFiles: Set<String>) {
            self.visitCount = visitCount
            self.paymentCount = paymentCount
            self.obsoleteFiles = obsoleteFiles
        }
    }

    enum Item {
        static let contents = "contents.json"
        static let journal = "journal.sqlite"
        static let ledger = "ledger.sqlite"
        static let settings = "settings.json"
        static let photos = "Photos/"
    }

    // MARK: - Making one

    /// - Parameters:
    ///   - url: Where the file goes. It appears there only when it is whole.
    ///   - password: `nil` or empty for a file anyone who has it can read.
    ///   - progress: From 0 to 1, called from any thread.
    @discardableResult
    public static func write(
        _ source: Source, to url: URL, password: String? = nil, now: Date = .now, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> BackupContents {
        try await write(source, to: url, password: password, rounds: BackupHeader.rounds, now: now, progress: progress)
    }

    /// The same, with fewer rounds for the tests.
    static func write(
        _ source: Source, to url: URL, password: String?, rounds: UInt32, now: Date, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> BackupContents {
        guard source.journal.kind == .personal, source.ledger?.kind != .demo else { throw BackupError.notPersonal }
        let staging = try Staging()
        defer { staging.remove() }

        let journal = staging.file(Item.journal)
        try await source.journal.copyForBackup(to: journal)
        // Read back as a restore would: what can't be read isn't handed out.
        let rows = try JournalStore.rows(inBackupAt: journal)
        var ledger: URL?, ledgerRows: LedgerRows?
        if let store = source.ledger {
            let file = staging.file(Item.ledger)
            try await store.copyForBackup(to: file)
            ledger = file
            ledgerRows = try LedgerStore.rows(inBackupAt: file)
        }

        let photos = JournalStore.photoNames(in: rows).sorted().compactMap { name in
            let file = source.photos.appending(path: name, directoryHint: .notDirectory)
            return size(of: file).map { (name: name, file: file, size: $0) }
        }
        let contents = BackupContents(
            rows, ledgerRows, photos: Set(photos.map(\.name)), madeAt: now, appVersion: source.appVersion
        )

        var header = BackupHeader(isSealed: password?.isEmpty == false, rounds: rounds)
        let key = header.isSealed ? try header.lock(with: password ?? "") : nil
        let unfinished = staging.file("backup")
        guard FileManager.default.createFile(atPath: unfinished.path(percentEncoded: false), contents: nil) else { throw BackupError.notWritten }
        let handle = try FileHandle(forWritingTo: unfinished)
        defer { try? handle.close() }
        var writer = try BackupWriter(to: handle, header: header, key: key)

        let databases = [journal, ledger].compactMap(\.self)
        let total = photos.reduce(Int64(0)) { $0 + $1.size } + databases.reduce(Int64(0)) { $0 + (size(of: $1) ?? 0) }
        var done: Int64 = 0
        func copied(_ count: Int) {
            done += Int64(count)
            progress(min(1, Double(done) / Double(max(total, 1))))
        }
        // The contents come first, so that looking inside doesn't take a while.
        try writer.add(Item.contents, encoder.encode(contents))
        try writer.add(Item.settings, encoder.encode(source.settings))
        for file in databases { try writer.add(file.lastPathComponent, contentsOf: file, size: size(of: file) ?? 0, copied: copied) }
        for photo in photos { try writer.add(Item.photos + photo.name, contentsOf: photo.file, size: photo.size, copied: copied) }
        try writer.finish()
        try handle.close()
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: unfinished, to: url)
        return contents
    }

    // MARK: - Looking inside

    /// Whether to ask for a password. Also says at once if it is another file.
    public static func needsPassword(at url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try BackupReader.header(of: file).isSealed
    }

    /// Reads the whole file, and changes nothing. Only what comes out of here
    /// can be brought back.
    public static func check(
        _ url: URL, password: String? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> CheckedBackup {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let header = try BackupReader.header(of: file), key = try key(for: header, password)
        let staging = try Staging()
        defer { staging.remove() }
        let total = Double(max(size(of: url) ?? 1, 1))

        var reader = try BackupReader(file, header: header, key: key)
        guard let first = try reader.next(), first.name == Item.contents,
              var contents = try? decoder.decode(BackupContents.self, from: reader.data(atMost: 1 << 16))
        else { throw BackupError.damaged }
        guard contents.kind == .personal else { throw BackupError.sample }

        var settings = BackupSettings(), photos: Set<String> = [], seen: Set<String> = [first.name]
        while let item = try reader.next() {
            guard seen.insert(item.name).inserted else { throw BackupError.damaged }
            switch item.name {
            case Item.journal, Item.ledger:
                try copy(&reader, to: staging.file(item.name)) { progress(Double($0) / total) }
            case Item.settings:
                let data = try reader.data(atMost: 1 << 20)
                guard let read = try? decoder.decode(BackupSettings.self, from: data) else { throw BackupError.damaged }
                settings = read
            case let name where name.hasPrefix(Item.photos):
                let photo = String(name.dropFirst(Item.photos.count))
                if photo.hasPrefix(Moment.samplePrefix) { throw BackupError.sample }
                guard isPhotoName(photo) else { throw BackupError.damaged }
                photos.insert(photo)
            default:
                // The format's own version would say so, had this been left to chance.
                throw BackupError.newerVersion
            }
            progress(min(1, Double(reader.bytesRead) / total))
        }
        guard seen.contains(Item.journal), seen.contains(Item.ledger) == contents.hasMoney, photos.count == contents.fileCount else {
            throw BackupError.damaged
        }

        let journal = try JournalStore.rows(inBackupAt: staging.file(Item.journal))
        let ledger = try contents.hasMoney ? LedgerStore.rows(inBackupAt: staging.file(Item.ledger)) : nil
        // Shown to the user as it was found, not as the file claims.
        contents = BackupContents(journal, ledger, photos: photos, madeAt: contents.madeAt, appVersion: contents.appVersion)
        progress(1)
        return CheckedBackup(contents: contents, settings: settings, url: url, header: header, key: key, journal: journal, ledger: ledger)
    }

    // MARK: - Bringing it back

    /// - Parameters:
    ///   - withMoney: Takes the payments too, if the backup has any. Without
    ///     them the ledger here stays exactly as it is.
    ///   - photos: The folder the photos go to.
    public static func restore(
        _ backup: CheckedBackup, _ way: Way, withMoney: Bool, into journal: JournalStore, _ ledger: LedgerStore, photos folder: URL,
        now: Date = .now, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Outcome {
        guard journal.kind == .personal, ledger.kind == .personal else { throw BackupError.notPersonal }
        let staging = try Staging()
        defer { staging.remove() }
        func isThere(_ name: String) -> Bool { (size(of: folder.appending(path: name, directoryHint: .notDirectory)) ?? 0) > 0 }

        // The photos first, under other names, so a visit never points at a
        // photo that is still to come.
        let wanted = try await journal.photosToBring(from: backup.journal, replacing: way == .replace, isThere: isThere)
        let found = try wanted.isEmpty ? [] : unpack(wanted, of: backup, into: staging, progress: progress)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var placed: [URL] = []
        do {
            for name in found where !isThere(name) {
                let final = folder.appending(path: name, directoryHint: .notDirectory)
                // An empty file is no photo, and would be in the way.
                try? FileManager.default.removeItem(at: final)
                try FileManager.default.moveItem(at: staging.file(name), to: final)
                placed.append(final)
            }
            try Task.checkCancellation()

            let isReplacing = way == .replace, money = withMoney ? backup.ledger : nil, rows = backup.journal
            // One inside the other: the ledger is written only if the journal
            // was, and a mistake in either undoes both.
            let outcome = try await ledger.writer.write { ledgerDB in
                let paymentCount = try money.map { try LedgerStore.take($0, replacing: isReplacing, now: now, ledgerDB) } ?? 0
                let restored = try journal.writer.write { db in
                    try JournalStore.take(rows, replacing: isReplacing, hasPayment: { try LedgerStore.hasPayment(for: $0, ledgerDB) }, now: now, db)
                }
                return Outcome(visitCount: restored.visitCount, paymentCount: paymentCount, obsoleteFiles: restored.obsoleteFiles)
            }
            progress(1)
            return outcome
        } catch {
            for file in placed { try? FileManager.default.removeItem(at: file) }
            if let error = error as? DatabaseError, error.resultCode == .SQLITE_CONSTRAINT { throw BackupError.damaged }
            throw error
        }
    }

    /// Reads the file a second time for its photos, and the whole of it again:
    /// it may have been changed since it was checked.
    private static func unpack(
        _ wanted: Set<String>, of backup: CheckedBackup, into staging: Staging, progress: @Sendable (Double) -> Void
    ) throws -> [String] {
        let file = try FileHandle(forReadingFrom: backup.url)
        defer { try? file.close() }
        guard try BackupReader.header(of: file) == backup.header else { throw BackupError.damaged }
        let total = Double(max(size(of: backup.url) ?? 1, 1))
        var reader = try BackupReader(file, header: backup.header, key: backup.key), found: [String] = []
        while let item = try reader.next() {
            let name = String(item.name.dropFirst(Item.photos.count))
            if item.name.hasPrefix(Item.photos), wanted.contains(name), item.size > 0 {
                guard isPhotoName(name) else { throw BackupError.damaged }
                try copy(&reader, to: staging.file(name))
                #if os(iOS)
                // As the camera's own: readable from the first unlock on.
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: staging.file(name).path(percentEncoded: false)
                )
                #endif
                found.append(name)
            }
            progress(min(0.99, Double(reader.bytesRead) / total))
        }
        return found
    }

    // MARK: - Pieces

    /// The names the app gives its photos, and nothing a path could hide in.
    static func isPhotoName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (2...3).contains(parts.count), parts.count == 2 || parts[1] == "thumb" else { return false }
        return UUID(uuidString: parts[0]) != nil && ["heic", "jpeg", "jpg"].contains(parts[parts.count - 1])
    }

    private static func key(for header: BackupHeader, _ password: String?) throws -> SymmetricKey? {
        guard header.isSealed else { return nil }
        guard let password, !password.isEmpty else { throw BackupError.passwordNeeded }
        return try header.unlock(with: password)
    }

    private static func copy(_ reader: inout BackupReader, to url: URL, copied: (Int64) -> Void = { _ in }) throws {
        guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) else { throw BackupError.notWritten }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try reader.read { try file.write(contentsOf: $0) }
        copied(reader.bytesRead)
    }

    /// `nil` when there is no such file.
    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.size].flatMap { ($0 as? NSNumber)?.int64Value }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
    private static let decoder = JSONDecoder()

    /// A folder for one run, gone when it is over.
    private struct Staging {
        private let folder = URL.temporaryDirectory.appending(path: "daijin-backup-\(UUID().uuidString)", directoryHint: .isDirectory)

        init() throws {
            var attributes: [FileAttributeKey: Any] = [:]
            #if os(iOS)
            // Unreadable while the iPhone is locked, except by the run that is
            // under way.
            attributes[.protectionKey] = FileProtectionType.completeUnlessOpen
            #endif
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        }

        func file(_ name: String) -> URL { folder.appending(path: name, directoryHint: .notDirectory) }
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }
}

/// A backup that was read to its end and is whole. Nothing of it is in the
/// journal yet.
public struct CheckedBackup: Sendable {
    public let contents: BackupContents
    /// Of the iPhone it was made on. For the caller to put in place.
    public let settings: BackupSettings
    let url: URL
    let header: BackupHeader
    let key: SymmetricKey?
    let journal: BackupRows
    let ledger: LedgerRows?
}

extension BackupContents {
    /// - Parameter photos: The files that are there, thumbnails too.
    init(_ journal: BackupRows, _ ledger: LedgerRows?, photos: Set<String>, madeAt: Date, appVersion: String) {
        let visits = journal["visit"].filter { $0.text("deletedAt") == nil }, taken = visits.compactMap { $0.text("fileName") }
        let days = visits.compactMap { $0["startedAt"].flatMap(Date.fromDatabaseValue) }
        self.init(
            kind: .personal, madeAt: madeAt, appVersion: appVersion, visitCount: visits.count, placeCount: journal["place"].count,
            savedCount: journal["savedPlace"].count, companionCount: journal["companion"].count,
            photoCount: taken.count { photos.contains($0) }, missingPhotoCount: taken.count { !photos.contains($0) },
            firstVisitAt: days.min(), lastVisitAt: days.max(), paymentCount: ledger.map { $0.rows["ledgerEntry"].count }, fileCount: photos.count
        )
    }
}
