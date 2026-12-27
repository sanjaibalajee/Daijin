import SwiftUI

/// A stamp being pressed on: it comes down a little large and turned, and
/// settles. Once, when it first shows. Under Reduce Motion it fades in; the
/// hand feels it either way.
struct StampLanding<Mark: View>: View {
    @ViewBuilder var mark: Mark
    @State private var lands = 0
    @State private var contacts = 0
    @State private var isThere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        mark
            .modifier(Landing(count: lands))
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
                    try? await Task.sleep(for: .seconds(Motion.landing.duration * 0.4))
                }
                contacts += 1
            }
            .sensoryFeedback(Haptic.stamp, trigger: contacts)
    }
}

private struct Landing: ViewModifier {
    var count: Int

    private struct Press {
        var scale: CGFloat = 1
        var turn: Double = 0
        var opacity: Double = 1
    }

    func body(content: Content) -> some View {
        // A stamp lands like everything else that does.
        let spring = Motion.landing
        content.keyframeAnimator(initialValue: Press(), trigger: count) { mark, press in
            mark
                .scaleEffect(press.scale)
                .rotationEffect(.degrees(press.turn))
                .opacity(press.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                MoveKeyframe(1.4)
                SpringKeyframe(1, duration: spring.duration, spring: spring)
            }
            KeyframeTrack(\.turn) {
                MoveKeyframe(-8)
                SpringKeyframe(0, duration: spring.duration, spring: spring)
            }
            KeyframeTrack(\.opacity) {
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.12)
            }
        }
    }
}
