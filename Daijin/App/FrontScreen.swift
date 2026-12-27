import PhotosUI
import SafariServices
import UIKit

/// What lies over the tabs, for something from outside the app that wants to
/// show a screen of its own: a notification, the widget, a control.
enum FrontScreen {
    /// The controller that has something over it. `nil` when nothing has.
    static var covered: UIViewController? {
        UIApplication.shared.connectedScenes.lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .first { $0.presentedViewController != nil }
    }

    /// Whether a sheet is coming or going right now.
    static var isMoving: Bool {
        var front = covered?.presentedViewController
        while let sheet = front {
            if sheet.isBeingPresented || sheet.isBeingDismissed { return true }
            front = sheet.presentedViewController
        }
        return false
    }

    /// Whether a sheet on screen refuses to be swiped away, as one with
    /// something unsaved in it does.
    static func isHeld(_ root: UIViewController) -> Bool {
        var front = root.presentedViewController
        while let sheet = front {
            if sheet.isModalInPresentation { return true }
            front = sheet.presentedViewController
        }
        return false
    }

    /// Closes whatever was left open, except something with unsaved work.
    static func clear() {
        guard let covered, !isHeld(covered) else { return }
        covered.dismiss(animated: true)
    }

    /// Whether a page of the system's own lies on top: sharing, Files, Photos or a web page.
    static func hasSystemSheet(in scene: UIWindowScene) -> Bool {
        var front = scene.keyWindow?.rootViewController?.presentedViewController
        while let sheet = front {
            if sheet is UIActivityViewController || sheet is UIDocumentPickerViewController || sheet is PHPickerViewController || sheet is SFSafariViewController {
                return true
            }
            front = sheet.presentedViewController
        }
        return false
    }
}

/// A question iOS asks over the app because Daijin wanted something: a
/// permission, or signing in. It takes the app out of front for a moment, which
/// looks the same as leaving, so whoever asks says so here.
enum SystemQuestion {
    private static var open = 0
    static var isUp: Bool { open > 0 }

    static func during<Answer: Sendable>(_ ask: () async throws -> Answer) async rethrows -> Answer {
        open += 1
        defer { open -= 1 }
        return try await ask()
    }
}
