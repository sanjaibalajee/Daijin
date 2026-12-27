import Foundation
import Photos

/// Puts a picture into the iPhone's Photos. Daijin can add there and never look.
nonisolated enum PhotosApp {
    enum Problem: Error { case refused }

    /// - Parameter takenAt: The day Photos files it under. Left out, that is today.
    static func add(_ file: URL, takenAt: Date? = nil) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw Problem.refused }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: file, options: nil)
            if let takenAt { request.creationDate = takenAt }
        }
    }

    /// What went wrong, and how to go on.
    static func words(for error: any Error, saving what: String) -> String {
        if case Problem.refused = error { return "Daijin may not add to Photos. You can allow it in the iPhone’s Settings, under Apps." }
        return "The \(what) couldn’t be saved. Your iPhone may be full. Try again."
    }
}
