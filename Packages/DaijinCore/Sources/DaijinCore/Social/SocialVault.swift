import Foundation

/// Owns the two social files and is the only code that knows about both.
///
/// As with the ledger and the journal, what belongs to the real account and
/// what belongs to the sample ledger never share a file or a query. The sample
/// one talks to `ScriptedSocial` and nothing else.
public final class SocialVault: Sendable {
    public static let personalFileName = "social.sqlite"
    public static let demoFileName = "social-demo.sqlite"

    public let personal: SocialStore
    /// Opened when somebody first looks at the sample.
    public var demo: SocialStore { sample.value }
    private let sample: OnFirstUse<SocialStore>

    /// - Parameter directory: A folder reserved for these two files.
    public init(directory: URL, now: Date = .now) throws {
        try Self.prepare(directory)
        personal = try SocialStore(url: directory.appending(path: Self.personalFileName), kind: .personal, now: now)
        let file = directory.appending(path: Self.demoFileName)
        sample = .sample {
            try SocialStore(url: file, kind: .demo, now: now)
        } memory: {
            try .inMemory(kind: .demo, now: now)
        }
    }

    private init(personal: SocialStore, demo: SocialStore) {
        self.personal = personal
        sample = OnFirstUse { demo }
    }

    public static func inMemory(now: Date = .now) throws -> SocialVault {
        SocialVault(
            personal: try .inMemory(kind: .personal, now: now),
            demo: try .inMemory(kind: .demo, now: now)
        )
    }

    public func store(for kind: LedgerKind) -> SocialStore {
        switch kind {
        case .personal: personal
        case .demo: demo
        }
    }

    /// Clears what the sample ledger's pretend friends left. The real
    /// account's file is out of reach by construction.
    public func clearDemo() async throws {
        try await demo.eraseAllRecords()
    }

    private static func prepare(_ directory: URL) throws {
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Everything here can be read again from the server or worked out from
        // the journal, and a session doesn't move to another phone, so none of
        // it goes into a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #if os(iOS)
        // Sending may finish in the background while the iPhone is locked.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path(percentEncoded: false)
        )
        #endif
    }
}
