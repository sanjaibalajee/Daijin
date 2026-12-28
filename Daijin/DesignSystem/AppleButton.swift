import AuthenticationServices
import SwiftUI

/// Apple's own Sign in with Apple button, as a capsule: black on white, white
/// on black. It only says it was tapped, so the same button serves the real
/// sheet and the sample's pretend one.
struct AppleButton: View {
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    static let height: CGFloat = 50

    var body: some View {
        Drawn(style: scheme == .dark ? .white : .black, action: action)
            .frame(height: Self.height)
            .frame(maxWidth: 420)
            // Its colors are fixed when it is made.
            .id(scheme)
            .accessibilityIdentifier("apple-sign-in")
    }

    private struct Drawn: UIViewRepresentable {
        var style: ASAuthorizationAppleIDButton.Style
        var action: () -> Void

        func makeCoordinator() -> Target { Target(action) }

        func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
            let button = ASAuthorizationAppleIDButton(authorizationButtonType: .signIn, authorizationButtonStyle: style)
            button.cornerRadius = AppleButton.height / 2
            button.addTarget(context.coordinator, action: #selector(Target.tapped), for: .touchUpInside)
            return button
        }

        func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) {
            context.coordinator.action = action
        }
    }

    final class Target: NSObject {
        var action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}
