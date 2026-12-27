import UIKit

/// The page's ground and the cat over everything while Daijin isn't in front,
/// so that the app switcher never shows what was open.
///
/// It listens to UIKit and draws with it: iOS takes its picture as soon as the
/// scene's "entered background" returns, and SwiftUI may answer a moment later.
/// Whenever the scene is active again the cover goes, whatever put it up.
///
/// iOS also takes the app out of front to ask something over it, and doesn't
/// say so. Where the app knows that it asked, there is no cover: the user is
/// still looking at the page underneath. In the background there always is one.
final class SwitcherCover: NSObject {
    static let shared = SwitcherCover()

    private weak var app: AppModel?
    private var window: UIWindow?

    func listen(for app: AppModel) {
        self.app = app
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willDeactivate), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(didEnterBackground), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(willEnterForeground), name: UIScene.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didActivate), name: UIScene.didActivateNotification, object: nil)
    }

    @objc private func willDeactivate(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene, !isQuestionUp(in: scene) else { return }
        cover(scene)
    }

    @objc private func didEnterBackground(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene else { return }
        app?.moneyLock.left(at: .now)
        cover(scene)
    }

    @objc private func willEnterForeground(_ note: Notification) {
        // Still covered, so nobody sees Money for a moment before it locks.
        app?.moneyLock.returned(at: .now)
    }

    @objc private func didActivate(_ note: Notification) { uncover() }

    /// The camera, a sheet of the system's or a question of iOS's that Daijin
    /// itself brought up.
    private func isQuestionUp(in scene: UIWindowScene) -> Bool {
        guard let app else { return false }
        if app.capture.session != nil || app.moneyLock.isAsking || SystemQuestion.isUp || FrontScreen.hasSystemSheet(in: scene) { return true }
        // The map asks for the location, and hears the answer only once there is one. No amount is on it then.
        return app.locator.access == .unknown && app.phase == .ready && app.tab == .map && !app.showsAmountsOutsideMoney
    }

    private func cover(_ scene: UIWindowScene) {
        guard window == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = CoverPage()
        window.overrideUserInterfaceStyle = scene.keyWindow?.overrideUserInterfaceStyle ?? .unspecified
        // Even if it ever stayed too long, the app under it could be used.
        window.isUserInteractionEnabled = false
        window.isHidden = false
        window.layoutIfNeeded()
        self.window = window
    }

    /// The one that fades is let go of first: leaving again meanwhile puts up another.
    private func uncover() {
        guard let leaving = window else { return }
        window = nil
        Motion.animate(Motion.fade) { leaving.alpha = 0 } completion: { leaving.isHidden = true }
    }
}

private final class CoverPage: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.accessibilityElementsHidden = true
        let cat = UIImageView(image: UIImage(resource: .Cat.sit))
        cat.contentMode = .scaleAspectFit
        cat.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cat)
        NSLayoutConstraint.activate([
            cat.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cat.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cat.widthAnchor.constraint(equalToConstant: 156),
            cat.heightAnchor.constraint(equalTo: cat.widthAnchor),
        ])
    }
}
