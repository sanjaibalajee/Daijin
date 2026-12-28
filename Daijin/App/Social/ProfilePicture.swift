import SwiftUI
import UIKit

/// A profile picture on its way out: the middle square, small, and nothing in
/// the file but the pixels.
enum ProfilePicture {
    /// Decoded no larger than needed, turned upright and cut to a square.
    nonisolated static func square(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 1_000,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height)
        return image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)).map { UIImage(cgImage: $0) }
    }

    /// The file to send, or `nil` when it couldn't be made. The caller removes it.
    @concurrent
    nonisolated static func file(from image: UIImage) async -> URL? {
        let raw = URL.temporaryDirectory.appending(path: UUID().uuidString + ".jpg"), ready = URL.temporaryDirectory.appending(path: UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: raw) }
        do {
            try image.jpegData(compressionQuality: 0.95)?.write(to: raw, options: .atomic)
            try PhotoShrinker.write(raw, to: ready, edge: PhotoShrinker.thumbEdge, goal: PhotoShrinker.thumbBytes)
            return ready
        } catch {
            return nil
        }
    }
}
