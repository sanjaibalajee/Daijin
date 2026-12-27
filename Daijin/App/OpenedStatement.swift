import DaijinCore
import Foundation
import UniformTypeIdentifiers

/// A bank's statement opened in Daijin from Mail or Files. It stays readable for
/// as long as this is held, and a copy iOS made for it goes with it.
final class OpenedStatement: Identifiable {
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

    static func isOne(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .commaSeparatedText)
    }
}

extension AppModel {
    /// Brings Money forward with this statement to look at. Whatever sheet is
    /// open goes first, except one with something unsaved in it.
    func openStatement(_ url: URL) {
        let file = OpenedStatement(url)
        Task { [weak self] in
            // The app may just be starting for it, or a sheet be on its way out.
            for _ in 0..<200 where self?.phase == .opening || FrontScreen.isMoving { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self else { return }
            guard phase == .ready else {
                problem = phase == .getStarted
                    ? "Finish setting up Daijin first, then open the statement again."
                    : "Your ledger isn’t open yet. Unlock your iPhone, then open the statement again."
                return
            }
            guard preferences.money != .hidden else {
                problem = "Money is put away. Bring it back in Settings, then open the statement again."
                return
            }
            guard let root = FrontScreen.covered else { return await show(file) }
            guard capture.session == nil, !FrontScreen.isHeld(root) else {
                problem = "Finish what you are doing first, then open the statement again."
                return
            }
            root.dismiss(animated: true) { Task { await self.show(file) } }
        }
    }

    private func show(_ statement: OpenedStatement) async {
        // A statement is about the user's own payments, never the sample's.
        if isDemo { await startPersonal() }
        preferences.money = .on
        moneyPath = []
        tab = .money
        statementToOpen = statement
    }
}
