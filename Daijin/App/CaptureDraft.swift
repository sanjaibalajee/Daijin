import DaijinCore
import Foundation

/// The last photo the user took and hasn't kept: what the camera handed over is
/// in a file beside it. Not a visit. Nothing reads it but the camera, and it is
/// never sent.
nonisolated struct CaptureDraft: Codable, Sendable {
    /// Long enough for a meal and the way home. After that nobody misses it.
    static let life: TimeInterval = 86_400

    var takenAt: Date
    var lens: Moment.Lens
    var coordinate: Coordinate?
    var accuracy: Double?
    /// The payment it was taken after.
    var window: CaptureWindow?
    /// The visit it is for, when there was one before the photo.
    var visit: Visit.ID?
    /// Only where the user said so themselves. Anything else is looked for again.
    var place: Place?
    var note = ""
    var company: [String] = []
    var audience: Visit.Audience?
    /// The user went away from it. Otherwise Daijin was closed while it was on
    /// screen, and shows it again by itself.
    var wasLeft = false

    var fix: PlaceMatcher.Fix? {
        guard let coordinate, let accuracy else { return nil }
        return PlaceMatcher.Fix(coordinate: coordinate, accuracy: accuracy)
    }
}

/// Holds the one draft there can be, in a folder of its own beside the kept
/// photos. It stays out of the iPhone's backup, and like the journal it can be
/// read from the first unlock on.
actor DraftShelf {
    private nonisolated let directory: URL
    private var photo: URL { directory.appending(path: "photo", directoryHint: .notDirectory) }
    private var words: URL { directory.appending(path: "draft.json", directoryHint: .notDirectory) }

    init(journalDirectory: URL) {
        directory = journalDirectory.appending(path: "Draft", directoryHint: .isDirectory)
    }

    /// A photo that was just taken, in place of the one before.
    func put(_ draft: CaptureDraft, photo data: Data) {
        remove()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try data.write(to: photo, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            write(draft)
        } catch {
            // It is still in memory, and half a draft is none.
            remove()
        }
    }

    /// What the user has said about it since. Nothing where the photo is gone.
    func update(_ draft: CaptureDraft) {
        guard FileManager.default.fileExists(atPath: photo.path(percentEncoded: false)) else { return }
        write(draft)
    }

    private func write(_ draft: CaptureDraft) {
        try? JSONEncoder().encode(draft).write(to: words, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The draft and its photo. One that is too old goes.
    func newest(at now: Date = .now) -> (draft: CaptureDraft, photo: Data)? {
        guard let draft = (try? Data(contentsOf: words)).flatMap({ try? JSONDecoder().decode(CaptureDraft.self, from: $0) }),
              abs(now.timeIntervalSince(draft.takenAt)) < CaptureDraft.life, let data = try? Data(contentsOf: photo)
        else {
            remove()
            return nil
        }
        return (draft, data)
    }

    /// Kept, thrown away, or erased with everything else.
    nonisolated func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}
