import DaijinCore
import Foundation

/// Copies the app made on the way to somewhere else: a backup before the save
/// panel took it, a picture before it was shared. Each is removed where it was
/// made, unless the app was ended first.
nonisolated enum LeftoverFiles {
    /// Only while nothing can be making one: before the first screen, and while everything is erased.
    @concurrent
    static func clear(in folder: URL = .temporaryDirectory) async {
        let manager = FileManager.default
        for url in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where isOurs(url.lastPathComponent) {
            try? manager.removeItem(at: url)
        }
    }

    private static func isOurs(_ name: String) -> Bool {
        name == "Recap" || name.hasPrefix("Picture-") || name.hasPrefix("daijin-backup-") || name.hasSuffix(".\(Backup.fileExtension)")
    }

    // MARK: - What other apps handed over

    /// Where iOS puts a copy of a file that Mail or Messages opens in Daijin.
    private static var inbox: URL { .documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory) }

    /// Everything another app ever handed over, for an erase.
    @concurrent
    static func clearInbox() async { try? FileManager.default.removeItem(at: inbox) }

    /// Removes a file that was opened, if it is such a copy. The user's own file stays where it is.
    static func removeIfCopy(_ url: URL) {
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().path(percentEncoded: false)
        guard folder.trimmingSuffix("/") == inbox.resolvingSymlinksInPath().path(percentEncoded: false).trimmingSuffix("/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

private nonisolated extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
