import SwiftUI

/// The one reaction there is: an outline until it is given, then solid.
struct PawButton: View {
    var isOn: Bool
    /// Whose visit it is, for VoiceOver.
    var name: String
    var set: (Bool) -> Void
    @State private var given = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A paw pressed down: it gathers, lands large and settles.
    private struct Press {
        var scale: CGFloat = 1
        var turn: Double = 0
    }

    var body: some View {
        Button {
            if !isOn { given += 1 }
            set(!isOn)
        } label: {
            Image(systemName: isOn ? "pawprint.fill" : "pawprint")
                .type(.title)
                .fontWeight(.regular)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(isOn ? Color.persimmon : Color.secondaryInk)
                .contentTransition(.opacity)
                .rotationEffect(.degrees(isOn ? -10 : 0))
                .scaleEffect(isOn ? 1.06 : 1)
                .motion(Motion.arrive, value: isOn)
                .keyframeAnimator(initialValue: Press(), trigger: reduceMotion ? 0 : given) { paw, press in
                    paw.scaleEffect(press.scale).rotationEffect(.degrees(press.turn))
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        CubicKeyframe(0.78, duration: 0.09)
                        CubicKeyframe(1.28, duration: 0.14)
                        SpringKeyframe(1, duration: 0.4, spring: Motion.landing)
                    }
                    KeyframeTrack(\.turn) {
                        CubicKeyframe(8, duration: 0.09)
                        CubicKeyframe(-12, duration: 0.14)
                        SpringKeyframe(0, duration: 0.4, spring: Motion.landing)
                    }
                }
                .overlay { if given > 0, !reduceMotion { PawBurst().id(given) } }
                .frame(minWidth: Row.target, minHeight: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Felt when it is given, not when it is taken back.
        .sensoryFeedback(Haptic.cat, trigger: given)
        .accessibilityLabel("Paw for \(name)")
        .accessibilityValue(isOn ? "Given" : "Not given")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("paw")
    }
}

/// A few small paws that jump off the one just given, once.
private struct PawBurst: View {
    @State private var isAway = false

    var body: some View {
        ZStack {
            ForEach(0..<5, id: \.self) { index in
                let angle = Angle.degrees(Double(index) * 36 - 162)
                let reach = isAway ? 30.0 : 10.0
                Image(systemName: "pawprint.fill")
                    .font(TextRole.stamp.font)
                    .foregroundStyle(index.isMultiple(of: 2) ? Color.persimmon : Tint.honey.color)
                    .rotationEffect(angle + .degrees(90))
                    .scaleEffect(isAway ? 0.5 : 0.8)
                    .offset(x: cos(angle.radians) * reach, y: sin(angle.radians) * reach)
            }
        }
        .dynamicTypeSize(.large)
        .opacity(isAway ? 0 : 1)
        .onAppear { withAnimation(Motion.gentle(Motion.arrive)) { isAway = true } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
