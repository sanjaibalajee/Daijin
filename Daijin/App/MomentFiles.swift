import CryptoKit
import DaijinCore
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Finds the files behind a `Moment` and hands out pictures of them.
///
/// A name that starts with `sample-` is one of the pictures the app ships for
/// the sample journal. Every other name is a file in `Moments/` inside the
/// journal's folder. Pictures are decoded off the main thread, at the size
/// asked for, and the last ones are kept in memory.
final class MomentFiles {
    /// `Journal/Moments/`, where the camera writes.
    let directory: URL
    private let bundle: Bundle
    private let cache = NSCache<NSString, UIImage>()
    /// The sizes in which a picture may be in memory, by its name.
    private var sizes: [String: Set<Int>] = [:]
    /// Pictures on their way, for whoever asks for the same one meanwhile.
    private var decoding: [String: Decoding] = [:]
    /// Finds a picture that isn't the journal's: a friend's, named by its path on
    /// the server and fetched the first time it is asked for.
    var elsewhere: ((String) async -> Fetched?)?

    struct Fetched {
        var url: URL
        /// The small picture in place of the photo, to save data. Not
        /// remembered under the photo's name, or it would still show on Wi-Fi.
        var isStandIn = false
    }

    init(journalDirectory: URL, bundle: Bundle = .main) {
        directory = journalDirectory.appending(path: "Moments", directoryHint: .isDirectory)
        self.bundle = bundle
        // About fifteen photos across the whole screen, or a few hundred thumbnails.
        cache.totalCostLimit = 96 << 20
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
        guard let url = remote?.url ?? url(named: name) else { return nil }
        let image = await decoded(url, pixels: pixels)
        if let image, remote?.isStandIn != true {
            cache.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? pixels * pixels * 4)
            sizes[name, default: []].insert(pixels)
        }
        return image
    }

    private final class Decoding {
        let task: Task<UIImage?, Never>
        /// How many still want it.
        var askers = 0

        init(_ task: Task<UIImage?, Never>) { self.task = task }
    }

    /// Decodes a picture once for everybody who asks at the same time. One that
    /// nobody wants any more, such as a row scrolled past, isn't begun.
    private func decoded(_ url: URL, pixels: Int) async -> UIImage? {
        let key = "\(url.absoluteString)@\(pixels)"
        let work = decoding[key] ?? Decoding(Task.detached(priority: .userInitiated) {
            Task.isCancelled ? nil : Self.decode(url, pixels: pixels)
        })
        decoding[key] = work
        work.askers += 1
        let image = await withTaskCancellationHandler {
            await work.task.value
        } onCancel: {
            Task { @MainActor in
                work.askers -= 1
                guard work.askers == 0 else { return }
                work.task.cancel()
                self.finish(work, key)
            }
        }
        finish(work, key)
        return image
    }

    private func finish(_ work: Decoding, _ key: String) {
        if decoding[key] === work { decoding[key] = nil }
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

    // MARK: - Writing

    /// The longest edge of a kept photo and of its thumbnail, in pixels.
    nonisolated static let photoEdge = 2_048
    nonisolated static let thumbEdge = 400

    /// Writes a photo the camera took as two files in `Moments/`: about 2,048
    /// pixels on its long edge, and a 400-pixel thumbnail. Each is written
    /// under a temporary name and moved into place, so a file with a photo's
    /// name is always whole. The caller adds the row after this returns.
    ///
    /// Only pixels are carried over, turned upright: where the photo was
    /// taken, the iPhone's model and everything else the camera wrote into the
    /// file stay behind.
    func write(_ data: Data, id: String = UUID().uuidString) async throws -> WrittenPhoto {
        let directory = directory
        return try await Task.detached(priority: .userInitiated) { try Self.encode(data, id: id, into: directory) }.value
    }

    private nonisolated static func encode(_ data: Data, id: String, into directory: URL) throws -> WrittenPhoto {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let photo = scaled(source, to: photoEdge), let thumb = scaled(source, to: thumbEdge)
        else { throw MomentFilesError.unreadable }
        let fileName = try put(photo, named: id, quality: 0.82, in: directory)
        do {
            let thumbName = try put(thumb, named: "\(id).thumb", quality: 0.7, in: directory)
            let bytes = try Data(contentsOf: directory.appending(path: fileName, directoryHint: .notDirectory))
            return WrittenPhoto(
                fileName: fileName, thumbName: thumbName, pixelWidth: photo.width, pixelHeight: photo.height, byteCount: bytes.count,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            )
        } catch {
            // Half a photo is no photo.
            try? FileManager.default.removeItem(at: directory.appending(path: fileName, directoryHint: .notDirectory))
            throw error
        }
    }

    private nonisolated static func scaled(_ source: CGImageSource, to edge: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// HEIC, or JPEG where the system can't make one. Returns the file's name.
    private nonisolated static func put(_ image: CGImage, named name: String, quality: Double, in directory: URL) throws -> String {
        for type in [UTType.heic, .jpeg] {
            let fileName = "\(name).\(type.preferredFilenameExtension ?? "heic")"
            let temporary = directory.appending(path: ".\(UUID().uuidString).tmp", directoryHint: .notDirectory)
            guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else { continue }
            // The image and how hard to squeeze it. No metadata is handed over.
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: temporary)
                continue
            }
            do {
                // Readable from the first unlock on, like the journal that names it.
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: temporary.path(percentEncoded: false)
                )
                let final = directory.appending(path: fileName, directoryHint: .notDirectory)
                try FileManager.default.moveItem(at: temporary, to: final)
                return fileName
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw error
            }
        }
        throw MomentFilesError.notWritten
    }

    /// How much the photos take. Counted off the main thread.
    func size() async -> Int64 { await FileSizes.total(of: directory) }

    /// Forgets what is in memory, after files were replaced or removed.
    func forgetPictures() {
        cache.removeAllObjects()
        sizes = [:]
    }

    // MARK: - Removing

    /// Removes these photos. Samples belong to the app and are left alone, and a
    /// name that is already gone is no error.
    func remove(_ names: some Sequence<String>) async throws {
        let names = Set(names).filter { !$0.hasPrefix(Moment.samplePrefix) }, urls = names.compactMap(url(named:))
        for name in names {
            for pixels in sizes.removeValue(forKey: name) ?? [] { cache.removeObject(forKey: Self.key(name, pixels)) }
        }
        try await Task.detached {
            for url in urls where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: url)
            }
        }.value
    }

    /// Removes photo files no row names: the app ended between writing the
    /// files and the row, or halfway through a file. Only names the camera's
    /// photos get, and only an hour after they were written, so a photo being
    /// kept right now is never touched.
    func removeStrays(keeping named: Set<String>) async throws {
        let directory = directory
        try await Task.detached(priority: .utility) {
            let manager = FileManager.default
            guard manager.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
            for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) {
                let name = url.lastPathComponent
                let stem = name.split(separator: ".").first.map(String.init) ?? ""
                guard !named.contains(name), UUID(uuidString: stem) != nil,
                      let written = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      written < .now - 3_600
                else { continue }
                try manager.removeItem(at: url)
            }
        }.value
    }

    /// Removes every photo taken on this iPhone.
    func removeAll() async throws {
        let directory = directory
        forgetPictures()
        try await Task.detached {
            guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
            try FileManager.default.removeItem(at: directory)
        }.value
    }
}

/// The two files of a photo that was just kept, and the facts its row holds.
nonisolated struct WrittenPhoto: Sendable {
    var fileName: String
    var thumbName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var byteCount: Int
    /// Of the photo file as it is on disk.
    var sha256: String
}

nonisolated enum MomentFilesError: Error {
    /// What the camera handed over is no picture.
    case unreadable
    case notWritten
}
