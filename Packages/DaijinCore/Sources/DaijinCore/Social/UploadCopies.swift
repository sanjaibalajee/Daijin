import Foundation

/// The folder of photos made ready for friends: for each kept photo a JPEG and
/// its thumbnail, under a name worked out from the photo's own.
///
/// They can be made again at any time, so one is only worth keeping while its
/// visit is one that friends may see.
public struct UploadCopies: Hashable, Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Where the copies of this photo are, or would be.
    public func files(for photoName: String) -> SocialPhotoFiles {
        let stem = Self.stem(photoName)
        return SocialPhotoFiles(
            photo: directory.appending(path: stem + ".jpg", directoryHint: .notDirectory),
            thumb: directory.appending(path: stem + "-t.jpg", directoryHint: .notDirectory)
        )
    }

    /// Removes the copies of every other photo. Folders, such as the one with
    /// friends' pictures, are left alone.
    public func removeAll(except photoNames: some Sequence<String>) {
        let kept = Set(photoNames.flatMap { [Self.stem($0) + ".jpg", Self.stem($0) + "-t.jpg"] })
        let manager = FileManager.default
        for url in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? true
            if !isFolder, !kept.contains(url.lastPathComponent) { try? manager.removeItem(at: url) }
        }
    }

    private static func stem(_ photoName: String) -> String { SocialPaths.uuid(named: "shared." + photoName) }
}
