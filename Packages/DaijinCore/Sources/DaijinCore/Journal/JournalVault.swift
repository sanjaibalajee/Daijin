import Foundation

/// Owns the two journal files and is the only code that knows about both.
///
/// As with `LedgerVault`, the personal journal and the demo never share a file,
/// a connection or a query, and clearing the demo only ever touches the demo's
/// file.
public final class JournalVault: Sendable {
    public static let personalFileName = "journal.sqlite"
    public static let demoFileName = "journal-demo.sqlite"

    public let personal: JournalStore
    /// Opened when somebody first looks at the sample.
    public var demo: JournalStore { sample.value }
    private let sample: OnFirstUse<JournalStore>

    /// - Parameter directory: A folder reserved for the journal and its photos.
    public init(directory: URL, now: Date = .now) throws {
        try Self.prepare(directory)
        personal = try JournalStore(url: directory.appending(path: Self.personalFileName), kind: .personal, now: now)
        let file = directory.appending(path: Self.demoFileName)
        sample = .sample {
            try JournalStore(url: file, kind: .demo, now: now)
        } memory: {
            try .inMemory(kind: .demo, now: now)
        }
        personal.currentZone = { .autoupdatingCurrent }
    }

    private init(personal: JournalStore, demo: JournalStore) {
        self.personal = personal
        sample = OnFirstUse { demo }
    }

    public static func inMemory(now: Date = .now) throws -> JournalVault {
        JournalVault(
            personal: try .inMemory(kind: .personal, now: now),
            demo: try .inMemory(kind: .demo, now: now)
        )
    }

    public func store(for kind: LedgerKind) -> JournalStore {
        switch kind {
        case .personal: personal
        case .demo: demo
        }
    }

    /// Fills the demo journal if it is empty and ties its visits to the demo
    /// ledger's payments. Returns the demo either way.
    ///
    /// - Parameter ledger: The demo ledger. Filled first if it is empty, because
    ///   the visits stand on its payments and run on its clock.
    @discardableResult
    public func loadDemo(alongside ledger: LedgerStore, now: Date = .now, calendar: Calendar) async throws -> JournalStore {
        try await DemoLedger.seedIfEmpty(ledger, now: now, calendar: calendar)
        try await DemoJournal.seedIfEmpty(demo, ledger: ledger, calendar: calendar)
        return demo
    }

    /// Clears the demo. Real places and visits are out of reach by construction.
    /// Returns the files of photos taken while looking around the demo, for the
    /// caller to remove now that no row names them. Sample pictures are not among them.
    @discardableResult
    public func clearDemo() async throws -> [String] {
        try await demo.eraseAllRecords()
    }

    private static func prepare(_ directory: URL) throws {
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Photos and visits can't be made again, so they are always backed up.
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try directory.setResourceValues(values)
        #if os(iOS)
        // The Apple Pay automation opens a capture window while the iPhone is
        // locked, so the journal is readable after the first unlock. That is why
        // no amount may ever be written here.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path(percentEncoded: false)
        )
        #endif
    }
}
