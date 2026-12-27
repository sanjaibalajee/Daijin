import Foundation
import Photos

/// Puts a picture into the iPhone's Photos. Daijin can add there and never look.
nonisolated enum PhotosApp {
    enum Problem: Error { case refused }

    /// - Parameter takenAt: The day Photos files it under. Left out, that is today.
    static func add(_ file: URL, takenAt: Date? = nil) async throws {
        try await add(takenAt: takenAt) { $0.addResource(with: .photo, fileURL: file, options: nil) }
    }

    /// The same for a photo that is in no file yet.
    static func add(_ photo: Data, takenAt: Date? = nil) async throws {
        try await add(takenAt: takenAt) { $0.addResource(with: .photo, data: photo, options: nil) }
    }

    @MainActor
    private static func isAllowed() async -> Bool {
        await SystemQuestion.during { await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized }
    }

    private static func add(takenAt: Date?, _ fill: @escaping @Sendable (PHAssetCreationRequest) -> Void) async throws {
        guard await isAllowed() else { throw Problem.refused }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            fill(request)
            if let takenAt { request.creationDate = takenAt }
        }
    }

    /// What went wrong, and how to go on.
    static func words(for error: any Error, saving what: String) -> String {
        if case Problem.refused = error { return "Daijin may not add to Photos. You can allow it in the iPhone’s Settings, under Apps." }
        return "The \(what) couldn’t be saved. Your iPhone may be full. Try again."
    }
}
