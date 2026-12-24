import DaijinCore
import Foundation

/// Hands the outbox the two JPEGs of a kept photo: the one friends see and
/// its thumbnail, both made by `PhotoShrinker` with nothing in them but the
/// picture.
///
/// The journal's own files are only read. What is made here sits in the
/// caches folder, where iOS may clear it; it is made again when asked for.
nonisolated struct SharedPhotos: SocialPhotoProviding {
    /// `Journal/Moments/`, where the camera writes.
    let moments: URL
    /// Where the app's own sample pictures are.
    let samples: URL?
    let cache: URL

    init(
        journalDirectory: URL, bundle: Bundle = .main,
        cache: URL = URL.cachesDirectory.appending(path: "SharedPhotos", directoryHint: .isDirectory)
    ) {
        moments = journalDirectory.appending(path: "Moments", directoryHint: .isDirectory)
        samples = bundle.resourceURL
        self.cache = cache
    }

    /// Off whichever actor asks: reading and writing a photo takes a moment.
    @concurrent
    func uploads(forPhoto fileName: String, thumb thumbName: String) async throws -> SocialPhotoFiles {
        // Both come from the photo, so the small one is the same picture.
        guard let source = url(named: fileName) else { throw CocoaError(.fileNoSuchFile) }
        // Named after the photo's name but not with it, so a file that is
        // already there can be used again.
        let stem = SocialPaths.uuid(named: "shared." + fileName)
        let files = SocialPhotoFiles(photo: cache.appending(path: stem + ".jpg"), thumb: cache.appending(path: stem + "-t.jpg"))
        if !Self.isReady(files.photo) {
            try PhotoShrinker.write(source, to: files.photo, edge: PhotoShrinker.photoEdge, goal: PhotoShrinker.photoBytes)
        }
        if !Self.isReady(files.thumb) {
            try PhotoShrinker.write(source, to: files.thumb, edge: PhotoShrinker.thumbEdge, goal: PhotoShrinker.thumbBytes)
        }
        return files
    }

    /// Removes everything made here, as when the user signs out.
    func removeAll() {
        try? FileManager.default.removeItem(at: cache)
    }

    /// The journal's file with this name: one of the app's samples when it
    /// starts with `sample-`, else a file in `Moments/`. `nil` for a name
    /// that is a path.
    func url(named name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), name != "..", name != "." else { return nil }
        if name.hasPrefix(Moment.samplePrefix) {
            return samples?.appending(path: name, directoryHint: .notDirectory)
        }
        return moments.appending(path: name, directoryHint: .notDirectory)
    }

    private static func isReady(_ file: URL) -> Bool {
        ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
    }
}
