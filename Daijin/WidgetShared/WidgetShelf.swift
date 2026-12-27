import DaijinCore
import Foundation

/// The folder the app and its widget share: one JSON file and the pictures it
/// names. The app writes, the widget only reads.
///
/// It needs an App Group, which is an entitlement. In a build signed without
/// it there is no such folder: the app then writes nothing, and the widget
/// shows the cat.
nonisolated struct WidgetShelf: Sendable {
    /// The one kind of widget there is.
    static let kind = "com.sanjaibalajee.daijin.visit"

    let folder: URL

    init?(bundle: Bundle = .main) {
        guard let group = bundle.object(forInfoDictionaryKey: "DaijinAppGroup") as? String, group.hasPrefix("group."),
              let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        folder = shared.appending(path: "Widget", directoryHint: .isDirectory)
    }

    private var file: URL { folder.appending(path: "snapshot.json", directoryHint: .notDirectory) }

    func picture(_ name: String) -> URL { folder.appending(path: name, directoryHint: .notDirectory) }

    func hasPicture(_ name: String) -> Bool { FileManager.default.fileExists(atPath: picture(name).path(percentEncoded: false)) }

    /// What was written last. `nil` with nothing there, or something an older version wrote.
    func read() -> WidgetSnapshot? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    /// Puts a picture there, whole or not at all. Readable from the first
    /// unlock on, like the journal: the Lock Screen draws while it is locked.
    func write(picture data: Data, named name: String) throws {
        try prepare()
        try data.write(to: picture(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Swaps in a new snapshot, whose pictures are there already, then removes
    /// every picture it doesn't name.
    func write(_ snapshot: WidgetSnapshot) throws {
        try prepare()
        try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let kept = snapshot.photos.union([file.lastPathComponent])
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where !kept.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Made again at any time, so it has no place in a backup.
    private func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }
}
