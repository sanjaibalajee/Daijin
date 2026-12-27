import SwiftUI
import UIKit

/// The camera screen stands upright however the iPhone is held, as Camera does:
/// over a table iOS would turn it back and forth. Only its symbols turn.
enum CaptureOrientation {
    static var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            }
        }
    }
}

extension PushDelegate {
    /// iOS asks the app's delegate, and there is one.
    @objc(application:supportedInterfaceOrientationsForWindow:)
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        CaptureOrientation.isHeld ? .portrait : .allButUpsideDown
    }
}

extension View {
    /// Keeps a symbol upright while the screen it is on doesn't turn.
    func staysUpright() -> some View { modifier(StaysUpright()) }
}

private struct StaysUpright: ViewModifier {
    @State private var turn = Angle.zero

    func body(content: Content) -> some View {
        content
            .rotationEffect(turn)
            .motion(Motion.quick, value: turn)
            .onAppear {
                UIDevice.current.beginGeneratingDeviceOrientationNotifications()
                follow()
            }
            .onDisappear { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification).receive(on: RunLoop.main)) { _ in follow() }
    }

    private func follow() {
        switch UIDevice.current.orientation {
        case .portrait: turn = .zero
        case .landscapeLeft: turn = .degrees(90)
        case .landscapeRight: turn = .degrees(-90)
        // Flat over a table, or not known: as it was.
        default: break
        }
    }
}
