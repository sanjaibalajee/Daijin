import DaijinCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist, so that a backup tapped in Files opens Daijin.
    nonisolated static let daijinBackup = UTType(exportedAs: "com.sanjaibalajee.daijin.backup", conformingTo: .data)
}

/// A backup the user picked, wherever they keep it. It stays readable for as
/// long as this is held. A copy iOS made for it goes with it.
final class BackupFile: Identifiable {
    let url: URL
    private let isBorrowed: Bool

    init(_ url: URL) {
        self.url = url
        isBorrowed = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isBorrowed { url.stopAccessingSecurityScopedResource() }
        LeftoverFiles.removeIfCopy(url)
    }

    /// Fetches it first where it is only in iCloud Drive or another service.
    @concurrent
    nonisolated static func fetch(_ url: URL) async throws {
        var refused: NSError?, isThere = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &refused) { found in
            isThere = FileManager.default.isReadableFile(atPath: found.path(percentEncoded: false))
        }
        if let refused { throw refused }
        guard isThere else { throw CocoaError(.fileReadNoSuchFile) }
    }
}

extension AppModel {
    /// When the user last put a backup somewhere.
    var lastBackupAt: Date? { preferences.lastBackupAt }

    /// Shows what is in a backup, over the whole app. Whatever sheet is open
    /// goes first, except one with something unsaved in it.
    func openBackup(_ url: URL) {
        let file = BackupFile(url)
        Task { [weak self] in
            // The picker it was chosen in may still be on its way out.
            for _ in 0..<40 where FrontScreen.isMoving { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self else { return }
            guard let root = FrontScreen.covered else {
                backupToOpen = file
                return
            }
            guard capture.session == nil, !FrontScreen.isHeld(root) else {
                problem = "Finish what you are doing first, then open the backup again."
                return
            }
            root.dismiss(animated: true) { self.backupToOpen = file }
        }
    }

    /// Writes the user's own journal into a file in the temporary folder, for
    /// the system's save panel to take from there.
    func makeBackup(withMoney: Bool, password: String?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard !isDemo, let journal = personalJournal, let ledger = personalStore else { throw BackupError.notPersonal }
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
        let file = URL.temporaryDirectory.appending(path: "Daijin \(day).\(Backup.fileExtension)", directoryHint: .notDirectory)
        try await Backup.write(
            .init(journal: journal, ledger: withMoney ? ledger : nil, photos: moments.directory, settings: settingsToKeep, appVersion: AppVersion.number),
            to: file, password: password, progress: progress
        )
        return file
    }
}

#if DEBUG
extension AppModel {
    private static var hasRehearsedRestore = false

    /// `-restoreScreen`: a backup of this very journal, opened again at once.
    func rehearseRestore() {
        guard phase == .ready, !isDemo, !Self.hasRehearsedRestore, UserDefaults.standard.string(forKey: "restoreScreen") != nil else { return }
        Self.hasRehearsedRestore = true
        Task {
            guard let file = try? await makeBackup(withMoney: true, password: nil, progress: { _ in }) else { return }
            openBackup(file)
        }
    }
}
#endif

/// How far a long piece of work on another thread has got.
@Observable
final class WorkProgress {
    private(set) var share = 0.0

    /// Many small steps a second are more than a bar can show.
    func follow(_ share: Double) { if share == 0 || share == 1 || share - self.share > 0.01 { self.share = share } }

    func start() { share = 0 }

    /// To hand to work that calls from any thread.
    var step: @Sendable (Double) -> Void {
        { [weak self] share in Task { @MainActor in self?.follow(share) } }
    }
}
