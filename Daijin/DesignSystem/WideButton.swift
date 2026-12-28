import SwiftUI

/// The main action at the bottom of a screen.
struct WideButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            WideLabel(title)
        }
        .prominentAction()
        .buttonBorderShape(.capsule)
    }
}

struct WideLabel: View {
    var title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            // "Ask Asha, Kabir and Meera" may take two lines.
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: Row.target)
    }
}

/// A secondary action as a light capsule: `buttonStyle(.quietCapsule)`.
struct QuietCapsuleStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal, Space.medium)
            .padding(.vertical, 7)
            .frame(minHeight: Row.target)
            // The system's own fill, which stands on the page and on a sheet's glass.
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .contentShape(.capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == QuietCapsuleStyle {
    static var quietCapsule: QuietCapsuleStyle { QuietCapsuleStyle() }
}

/// The other thing you could do, below a `WideButton`.
struct QuietButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: Row.target).contentShape(.rect)
        }
    }
}
