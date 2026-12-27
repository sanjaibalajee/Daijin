import SwiftUI

/// The main action at the bottom of a screen.
struct WideButton: View {
    var title: String
    /// Waiting for an answer: it can't be tapped again, and a spinner takes the place
    /// of the words once that takes longer than a moment.
    var isBusy: Bool
    var action: () -> Void
    @State private var showsWork = false

    init(_ title: String, isBusy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isBusy = isBusy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            WideLabel(title)
                .opacity(showsWork ? 0 : 1)
                .overlay { if showsWork { ProgressView().tint(Color.onAccent) } }
        }
        .prominentAction()
        .buttonBorderShape(.capsule)
        .allowsHitTesting(!isBusy)
        .accessibilityValue(isBusy ? "Working" : "")
        .task(id: isBusy) {
            guard isBusy else { return showsWork = false }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showsWork = true }
        }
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
    var tint: Tint?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(tint?.color ?? Color.primary)
            .padding(.horizontal, Space.medium)
            .padding(.vertical, 7)
            .frame(minHeight: Row.target)
            // The system's own fill, which stands on the page and on a sheet's glass.
            .background(tint?.soft ?? Color(uiColor: .tertiarySystemFill), in: .capsule)
            .contentShape(.capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == QuietCapsuleStyle {
    static var quietCapsule: QuietCapsuleStyle { QuietCapsuleStyle() }
    static func quietCapsule(_ tint: Tint) -> QuietCapsuleStyle { QuietCapsuleStyle(tint: tint) }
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
