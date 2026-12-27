import SwiftUI

extension View {
    /// Paws cross this line once, from left to right, whenever `arrivals`
    /// counts up, and the line comes in where they went. It stands under a
    /// photo and never on one. Under Reduce Motion the line only fades in.
    func pawsWalkIn(_ arrivals: Int) -> some View { modifier(PawsWalk(arrivals: arrivals)) }
}

private struct PawsWalk: ViewModifier {
    var arrivals: Int
    /// The arrivals that have walked. Behind `arrivals`, somebody is on the way.
    @State private var walked = 0
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let prints = 12
    /// So many show at once.
    private static let trail = 4

    private var isWalking: Bool { walked != arrivals }

    func body(content: Content) -> some View {
        content
            .opacity(isWalking ? 0 : 1)
            .offset(x: isWalking && !reduceMotion ? -Space.small : 0)
            // The words settle where the last paw went. While somebody walks they are only gone.
            .motion(Motion.arrive, value: walked)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { if isWalking, !reduceMotion { path } }
            .task(id: arrivals) {
                guard isWalking else { return }
                step = 0
                if reduceMotion {
                    try? await Task.sleep(for: Motion.fadeDuration)
                } else {
                    for next in 0..<(Self.prints + Self.trail) {
                        step = next
                        do { try await Task.sleep(for: .milliseconds(80)) } catch { break }
                    }
                }
                walked = arrivals
            }
    }

    private var path: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.prints, id: \.self) { print in
                Image(systemName: "pawprint.fill")
                    .font(TextRole.stamp.font)
                    .imageScale(.small)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color.secondaryInk)
                    // Toes first, one foot after the other.
                    .rotationEffect(.degrees(90))
                    .offset(y: print.isMultiple(of: 2) ? -5 : 5)
                    .opacity((step - Self.trail + 1...step).contains(print) ? 1 : 0)
                    .frame(maxWidth: .infinity)
            }
        }
        .motion(Motion.fade, value: step)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
