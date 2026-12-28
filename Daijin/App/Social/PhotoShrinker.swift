import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes the picture that leaves the phone: a plain JPEG of the pixels and
/// nothing else.
///
/// A photo as the camera keeps it says where it was taken, on what, and when.
/// None of that goes to the server. The pixels are drawn afresh, so nothing of
/// the old file is copied across, and then every part of the new file that
/// isn't the picture itself is cut out: no EXIF, no GPS, no XMP, no maker
/// notes, no comments.
nonisolated enum PhotoShrinker {
    enum Failure: Error {
        /// Not a picture this iPhone can read.
        case unreadable
        /// Couldn't be made small enough, or couldn't be written.
        case unwritable
    }

    /// The photo friends see: 1600 pixels on its long edge, about 300 KB.
    static let photoEdge = 1600
    static let photoBytes = 320_000
    /// The small one for a pin or a grid.
    static let thumbEdge = 400
    static let thumbBytes = 60_000
    /// What the server takes at most, whatever the picture.
    static let byteLimit = 1_048_576

    /// Writes `source` as a JPEG at `destination`, upright, no longer than
    /// `edge` pixels on its long side, aiming for `goal` bytes.
    static func write(_ source: URL, to destination: URL, edge: Int, goal: Int) throws {
        let data = try jpeg(from: source, edge: edge, goal: goal)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        } catch {
            throw Failure.unwritable
        }
    }

    static func jpeg(from source: URL, edge: Int, goal: Int) throws -> Data {
        let image = try pixels(of: source, edge: edge)
        // Coarser until it fits. The last step is taken even over the goal,
        // as long as the server will have it.
        var smallest: Data?
        for quality in [0.82, 0.74, 0.66, 0.58, 0.5, 0.4] {
            let data = try scrubbed(encoded(image, quality: quality))
            if data.count <= goal { return data }
            smallest = data
        }
        guard let smallest, smallest.count <= byteLimit else { throw Failure.unwritable }
        return smallest
    }

    /// The picture turned upright, scaled down and drawn onto a fresh sRGB
    /// canvas with no transparency. Only pixels come out of this.
    private static func pixels(of source: URL, edge: Int) throws -> CGImage {
        guard let file = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw Failure.unreadable
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary), scaled.width > 0, scaled.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(
                  data: nil, width: scaled.width, height: scaled.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw Failure.unreadable }
        let whole = CGRect(x: 0, y: 0, width: scaled.width, height: scaled.height)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(whole)
        canvas.interpolationQuality = .high
        canvas.draw(scaled, in: whole)
        guard let image = canvas.makeImage() else { throw Failure.unreadable }
        return image
    }

    private static func encoded(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure.unwritable }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw Failure.unwritable }
        return data as Data
    }

    /// A JPEG is a row of labelled parts before the picture data. This keeps
    /// the ones a decoder needs and drops the rest: the application parts
    /// (EXIF and XMP live in APP1, IPTC in APP13, a colour profile in APP2)
    /// and every comment. The canvas was sRGB, which is what a JPEG without a
    /// profile is taken to be.
    static func scrubbed(_ jpeg: Data) throws -> Data {
        let bytes = [UInt8](jpeg)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { throw Failure.unwritable }
        var kept: [UInt8] = [0xFF, 0xD8]
        kept.reserveCapacity(bytes.count)
        var at = 2
        while at + 4 <= bytes.count {
            guard bytes[at] == 0xFF else { throw Failure.unwritable }
            let marker = bytes[at + 1]
            // Start of the picture data: everything from here on is kept as is.
            if marker == 0xDA {
                kept.append(contentsOf: bytes[at...])
                return Data(kept)
            }
            let length = Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            guard length >= 2, at + 2 + length <= bytes.count else { throw Failure.unwritable }
            let part = bytes[at..<(at + 2 + length)]
            let isApplication = (0xE0...0xEF).contains(marker), isComment = marker == 0xFE
            // The one application part that stays is the bare "this is a
            // JPEG" header: sixteen bytes, version and density, no thumbnail.
            let isPlainHeader = marker == 0xE0 && length == 16 && part.dropFirst(4).starts(with: [0x4A, 0x46, 0x49, 0x46, 0x00])
            if isPlainHeader || (!isApplication && !isComment) {
                kept.append(contentsOf: part)
            }
            at += 2 + length
        }
        // No picture data was found.
        throw Failure.unwritable
    }
}
