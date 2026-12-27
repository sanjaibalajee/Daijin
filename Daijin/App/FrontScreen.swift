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
}
