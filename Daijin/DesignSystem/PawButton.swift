import SwiftUI

/// The one reaction there is: an outline until it is given, then solid.
struct PawButton: View {
    var isOn: Bool
    /// Whose visit it is, for VoiceOver.
    var name: String
    var set: (Bool) -> Void
    @State private var given = 0

    var body: some View {
        Button {
            if !isOn { given += 1 }
            set(!isOn)
        } label: {
            Image(systemName: isOn ? "pawprint.fill" : "pawprint")
                .type(.title)
                .fontWeight(.regular)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(isOn ? Color.primary : Color.secondaryInk)
                .contentTransition(.opacity)
                .rotationEffect(.degrees(isOn ? -10 : 0))
                .scaleEffect(isOn ? 1.06 : 1)
                .motion(Motion.arrive, value: isOn)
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
