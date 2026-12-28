import DaijinCore
import SwiftUI

/// A stamp being pressed on: it comes down a little large and turned, and
/// settles. Once, when it first shows. Under Reduce Motion it fades in; the
/// hand feels it either way.
struct StampLanding: View {
    var kind: Stamp.Kind
    @State private var lands = 0
    @State private var contacts = 0
    @State private var isThere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Press {
        var scale: CGFloat = 1
        var turn: Double = 0
        var opacity: Double = 1
    }

    /// A stamp lands like everything else that does.
    private static let spring = Motion.landing

    var body: some View {
        StampMark(kind: kind)
            .keyframeAnimator(initialValue: Press(), trigger: lands) { content, press in
                content
                    .scaleEffect(press.scale)
                    .rotationEffect(.degrees(press.turn))
                    .opacity(press.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(1.4)
                    SpringKeyframe(1, duration: Self.spring.duration, spring: Self.spring)
                }
                KeyframeTrack(\.turn) {
                    MoveKeyframe(-8)
                    SpringKeyframe(0, duration: Self.spring.duration, spring: Self.spring)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0)
                    LinearKeyframe(1, duration: 0.12)
                }
            }
            .opacity(isThere ? 1 : 0)
            .task {
                guard !isThere else { return }
                // After the screen it lands on has settled.
                try? await Task.sleep(for: .milliseconds(350))
                if reduceMotion {
                    withAnimation(Motion.fade) { isThere = true }
                } else {
                    isThere = true
                    lands += 1
                    // The moment it touches the page.
                    try? await Task.sleep(for: .seconds(Self.spring.duration * 0.4))
                }
                contacts += 1
            }
            .sensoryFeedback(Haptic.stamp, trigger: contacts)
    }
}
