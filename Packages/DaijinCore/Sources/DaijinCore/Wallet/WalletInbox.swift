import Foundation
import Synchronization

public enum WalletInboxError: Error, Equatable, Sendable {
    /// Apple Pay isn't set up in Daijin, or was turned off.
    case turnedOff
    case notSaved
}

/// Where taps wait until the ledger can be opened.
///
/// The ledger is sealed while the iPhone is locked, and that must stay so. A tap
/// is therefore written to a new file of its own, which iOS allows on a locked
/// phone with "complete unless open" protection and seals as it is closed. After
/// unlocking, each file is added to the ledger and then removed. The file's name
/// is the tap's ID, so stopping between those two steps can't add it twice.
public final class WalletInbox: Sendable {
    public struct Waiting: Sendable {
        public let tap: WalletTap
        let file: URL
    }

    private let directory: URL
    /// Turning off and saving never overlap: a tap is either refused or kept.
    private let lock = Mutex(())
    private static let suffix = "tap"

    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Setup

    /// Which card taps go to. Two made-up identifiers and nothing else, because
    /// it has to be readable while the iPhone is locked.
    private struct Setup: Codable {
        var accountID: Account.ID
    }

    private enum State {
        case off
        case on(Account.ID)
        /// Saved, but unreadable for now. The ledger knows the card.
        case unreadable
    }

    private var setupFile: URL { directory.appending(path: "setup.json") }

    public func turnOn(for accountID: Account.ID) throws {
        try lock.withLock { _ in
            if case .on(accountID) = state() { return }
            var directory = directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Waiting taps belong to this phone only.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try write(JSONEncoder().encode(Setup(accountID: accountID)), to: setupFile, .completeFileProtectionUntilFirstUserAuthentication)
        }
    }

    public func turnOff() throws {
        try lock.withLock { _ in try removeIfPresent(setupFile) }
    }

    private func state() -> State {
        guard FileManager.default.fileExists(atPath: setupFile.path(percentEncoded: false)) else { return .off }
        guard let data = try? Data(contentsOf: setupFile), let setup = try? JSONDecoder().decode(Setup.self, from: data) else {
            return .unreadable
        }
        return .on(setup.accountID)
    }

    // MARK: - Taps

    /// Returns only once the tap is on disk. Anything else throws.
    public func save(_ read: (Account.ID?) -> WalletTap) throws {
        try lock.withLock { _ in
            let accountID: Account.ID?
            switch state() {
            case .off: throw WalletInboxError.turnedOff
            case .on(let id): accountID = id
            case .unreadable: accountID = nil
            }
            let tap = read(accountID)
            do {
                let file = directory.appending(path: tap.id).appendingPathExtension(Self.suffix)
                try write(JSONEncoder().encode(tap), to: file, .completeFileProtectionUnlessOpen)
            } catch {
                throw WalletInboxError.notSaved
            }
        }
    }

    /// Taps that can be read now, oldest first. One the phone still keeps sealed
    /// stays where it is.
    public func waiting() throws -> [Waiting] {
        try lock.withLock { _ in
            try files().compactMap { file in
                guard let data = try? Data(contentsOf: file) else { return nil }
                return Waiting(tap: (try? JSONDecoder().decode(WalletTap.self, from: data)) ?? damaged(file), file: file)
            }
            .sorted { ($0.tap.receivedAt, $0.tap.id) < ($1.tap.receivedAt, $1.tap.id) }
        }
    }

    func remove(_ waiting: Waiting) throws {
        try lock.withLock { _ in try removeIfPresent(waiting.file) }
    }

    /// Throws away everything that waits.
    public func empty() throws {
        try lock.withLock { _ in
            for file in try files() { try removeIfPresent(file) }
        }
    }

    // MARK: - Files

    /// Something was paid, even if the file no longer says what.
    private func damaged(_ file: URL) -> WalletTap {
        let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
        return WalletTap(
            id: file.deletingPathExtension().lastPathComponent,
            amountText: nil, merchantText: nil, cardLabel: nil, time: nil, receivedAt: created ?? .now
        )
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
            .filter { $0.pathExtension == Self.suffix }
    }

    /// Atomic, so a half-written tap can never be mistaken for a whole one.
    private func write(_ data: Data, to file: URL, _ protection: Data.WritingOptions) throws {
        #if os(iOS)
        try data.write(to: file, options: [.atomic, protection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    private func removeIfPresent(_ file: URL) throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            // Another import was faster.
        }
    }
}
