import SwiftUI

/// One of a few things to pick with a tap: outlined, and filled with a check
/// once it is chosen. A row of them, never a wall.
struct ChoiceChip: View {
    var title: String
    var isOn: Bool
    @Environment(\.pageTint) private var tint

    var body: some View {
        HStack(spacing: Space.half) {
            // Never by its fill alone.
            if isOn { Image(systemName: "checkmark").font(TextRole.stamp.font) }
            Text(title).font(TextRole.sub.font)
        }
        .lineLimit(1)
        .foregroundStyle(isOn ? tint.ink : Color.primary)
        .padding(.horizontal, Space.row)
        .padding(.vertical, Space.half)
        .frame(minHeight: 34)
        .background(isOn ? tint.color : Color.clear, in: .capsule)
        .overlay { Capsule().strokeBorder(Color.secondaryInk.opacity(isOn ? 0 : 0.6)) }
        .frame(minHeight: Row.target)
        .contentShape(.rect)
        .motion(Motion.quick, value: isOn)
    }
}

/// Gives a little under the finger. Its own colors stay as they are.
struct ChipStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
