import Foundation

/// The folder behind an inbox: one new file per item, which iOS allows on a
/// locked phone with "complete unless open" protection and seals as it closes.
/// The caller makes sure two of these never run at once.
struct SealedFolder: Sendable {
    let directory: URL
    /// What an item's file ends in.
    let suffix: String

    // MARK: - On and off

    /// Says whether items are taken. Readable while the iPhone is locked, so it
    /// never holds anything about a payment.
    private var setupFile: URL { directory.appending(path: "setup.json") }

    var isOn: Bool { FileManager.default.fileExists(atPath: setupFile.path(percentEncoded: false)) }

    func setup() -> Data? { try? Data(contentsOf: setupFile) }

    func turnOn(_ setup: Data) throws {
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Waiting items belong to this phone only.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try write(setup, to: setupFile, .completeFileProtectionUntilFirstUserAuthentication)
    }

    func turnOff() throws { try remove(setupFile) }

    // MARK: - Items

    func save(_ data: Data, as id: String) throws {
        try write(data, to: directory.appending(path: id).appendingPathExtension(suffix), .completeFileProtectionUnlessOpen)
    }

    func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
            .filter { $0.pathExtension == suffix }
    }

    static func created(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
    }

    /// Atomic, so a half-written item can never be mistaken for a whole one.
    private func write(_ data: Data, to file: URL, _ protection: Data.WritingOptions) throws {
        #if os(iOS)
        try data.write(to: file, options: [.atomic, protection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    func remove(_ file: URL) throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            // Another import was faster.
        }
    }
}
