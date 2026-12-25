import DaijinCore
import ImageIO
import UIKit

/// Finds the files behind a `Moment` and hands out pictures of them.
///
/// A name that starts with `sample-` is one of the pictures the app ships for
/// the sample journal. Every other name is a file in `Moments/` inside the
/// journal's folder. Pictures are decoded off the main thread, at the size
/// asked for, and kept in memory while there is room.
final class MomentFiles {
    /// `Journal/Moments/`, where the camera writes.
    let directory: URL
    private let bundle: Bundle
    private let cache = NSCache<NSString, UIImage>()
    /// Finds a picture that isn't the journal's: a friend's, named by its path on
    /// the server and fetched the first time it is asked for.
    var elsewhere: ((String) async -> URL?)?

    init(journalDirectory: URL, bundle: Bundle = .main) {
        directory = journalDirectory.appending(path: "Moments", directoryHint: .isDirectory)
        self.bundle = bundle
    }

    // MARK: - Where

    /// The file with this name, whether or not it exists yet. `nil` for a
    /// sample the app doesn't ship, and for a name that is a path.
    func url(named name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), name != "..", name != "." else { return nil }
        if name.hasPrefix(Moment.samplePrefix) {
            return bundle.url(forResource: name, withExtension: nil)
        }
        return directory.appending(path: name, directoryHint: .notDirectory)
    }

    func photoURL(of moment: Moment) -> URL? { url(named: moment.fileName) }
    func thumbURL(of moment: Moment) -> URL? { url(named: moment.thumbName) }

    /// Makes `Moments/` if it isn't there, for the camera to write into.
    func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Pictures

    /// The small picture: for a pin, a grid or a row. At most `side` points on its long edge.
    func thumbnail(of moment: Moment, side: CGFloat = 132) async -> UIImage? {
        await picture(named: moment.thumbName, side: side)
    }

    /// The same by the thumbnail's name, which is all a pin on the map knows.
    func thumbnail(named name: String, side: CGFloat) async -> UIImage? {
        await picture(named: name, side: side)
    }

    /// The photo itself, no larger than it will be shown.
    func photo(of moment: Moment, side: CGFloat) async -> UIImage? {
        await picture(named: moment.fileName, side: side)
    }

    /// What is in memory already, for showing without a blank frame first.
    func remembered(_ name: String, side: CGFloat) -> UIImage? {
        cache.object(forKey: Self.key(name, Self.pixels(side)))
    }

    private func picture(named name: String, side: CGFloat) async -> UIImage? {
        let pixels = Self.pixels(side), key = Self.key(name, pixels)
        if let image = cache.object(forKey: key) { return image }
        let remote = name.contains("/") ? await elsewhere?(name) : nil
        guard let url = remote ?? url(named: name) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { Self.decode(url, pixels: pixels) }.value
        if let image { cache.setObject(image, forKey: key, cost: pixels * pixels * 4) }
        return image
    }

    private static func pixels(_ side: CGFloat) -> Int { Int((side * UITraitCollection.current.displayScale).rounded(.up)) }
    private static func key(_ name: String, _ pixels: Int) -> NSString { "\(name)@\(pixels)" as NSString }

    /// Reads only as much of the file as the size needs, and turns it upright.
    private nonisolated static func decode(_ url: URL, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    // MARK: - Removing

    /// Removes these photos. Samples belong to the app and are left alone, and a
    /// name that is already gone is no error.
    func remove(_ names: some Sequence<String>) async throws {
        let urls = Set(names).filter { !$0.hasPrefix(Moment.samplePrefix) }.compactMap(url(named:))
        cache.removeAllObjects()
        try await Task.detached {
            for url in urls where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: url)
            }
        }.value
    }

    /// Removes every photo taken on this iPhone.
    func removeAll() async throws {
        let directory = directory
        cache.removeAllObjects()
        try await Task.detached {
            guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
            try FileManager.default.removeItem(at: directory)
        }.value
    }
}
