import DaijinCore
import SwiftUI

/// A place as a small upright picture: a photo of it, or the sign for its kind
/// on a plain surface where nobody has taken one.
struct PlaceFace: View {
    var moment: Moment?
    var facts: SpotFacts
    var radius = Radius.thumbnail

    var body: some View {
        if let moment {
            MomentPhoto(moment: moment, place: facts.name, radius: radius)
        } else {
            Color.surfaceRaised
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    Image(systemName: facts.category.symbol)
                        .type(.title)
                        .fontWeight(.light)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(Color.secondaryInk)
                }
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// Friends as circles in a row. A chosen one stands out in full with a ring
/// that closes around it, and its name gets heavier.
struct FriendCircles: View {
    var friends: [SocialProfile]
    @Binding var chosen: [SocialProfile.ID]
    /// With one, choosing another lets go of the first.
    var most: Int

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.medium) {
                ForEach(friends) { friend in
                    let isOn = chosen.contains(friend.id)
                    Button { toggle(friend.id) } label: { FriendCircle(friend: friend, isOn: isOn) }
                        .buttonStyle(PressableStyle())
                        .disabled(!isOn && most > 1 && chosen.count >= most)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(friend.displayName)
                        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("friend-circle")
                }
            }
            // Room for the ring.
            .padding(.vertical, Space.half)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.horizontal, -Space.page)
        .sensoryFeedback(Haptic.selection, trigger: chosen)
    }

    private func toggle(_ id: SocialProfile.ID) {
        if chosen.contains(id) {
            chosen.removeAll { $0 == id }
        } else if most == 1 {
            chosen = [id]
        } else {
            chosen.append(id)
        }
    }
}

private struct FriendCircle: View {
    var friend: SocialProfile
    var isOn: Bool
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 68

    var body: some View {
        VStack(spacing: Space.small) {
            PersonMark(friend.displayName, picture: friend.avatarPath, side: 56)
                // As one picture, or the letter behind the face shows through it.
                .compositingGroup()
                .opacity(isOn ? 1 : 0.75)
                .overlay {
                    Circle()
                        .trim(from: 0, to: isOn ? 1 : 0)
                        .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(-4)
                }
            Text(friend.firstName)
                .font(TextRole.sub.font)
                .fontWeight(isOn ? .semibold : .regular)
                .foregroundStyle(isOn ? Color.primary : Color.secondaryInk)
                .lineLimit(1)
        }
        .frame(width: width)
        .motion(Motion.move, value: isOn)
    }
}

/// A few answers on one line, as plain words. The chosen one is heavier.
struct ChoiceLine<Value: Hashable>: View {
    struct Choice: Identifiable {
        var value: Value
        var name: String
        /// Over for today, such as lunch in the evening.
        var isOffered = true

        var id: Value { value }
    }

    var choices: [Choice]
    var chosen: Value?
    var identifier: String
    var pick: (Value) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.large) {
                ForEach(choices) { choice in
                    let isOn = choice.value == chosen
                    Button { pick(choice.value) } label: {
                        Text(choice.name)
                            .fontWeight(isOn ? .semibold : .regular)
                            .foregroundStyle(isOn ? Color.primary : Color.secondaryInk)
                            .frame(minWidth: Row.target, minHeight: Row.target, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!choice.isOffered)
                    .opacity(choice.isOffered ? 1 : 0.4)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier(identifier)
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.horizontal, -Space.page)
        .motion(Motion.quick, value: chosen)
    }
}

/// A row that shows more under itself.
struct UnfoldingRow: View {
    var symbol: String
    var title: String
    @Binding var isOpen: Bool

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: Space.medium) {
                IconSlot(symbol)
                Text(title).multilineTextAlignment(.leading).contentTransition(.opacity).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(TextRole.stamp.font)
                    .foregroundStyle(Color.secondaryInk)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Row.height)
        }
        .buttonStyle(PressableStyle())
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}
