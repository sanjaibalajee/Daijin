import SwiftUI

/// Daijin's cat. The poses are drawings; the breathing, blinking and hop are
/// added here. It is decoration, so VoiceOver skips it.
struct CatView: View {
    enum Pose { case sit, peek, sleep }

    var pose = Pose.sit
    @State private var pokes = 0
    @State private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much of the peeking drawing hangs below the ledge, as a share of its width.
    static let pawShare: CGFloat = 0.055

    var body: some View {
        Living(framesPerSecond: 15) { moment in
            drawing(isBlinking: moment.map(isBlinking) ?? false)
                .scaleEffect(y: moment.map(breath) ?? 1, anchor: .bottom)
        }
        .keyframeAnimator(initialValue: Hop(), trigger: pokes) { content, hop in
            content
                .scaleEffect(x: hop.width, y: hop.height, anchor: .bottom)
                .offset(y: hop.lift)
        } keyframes: { _ in
            KeyframeTrack(\.height) {
                CubicKeyframe(0.84, duration: 0.10)
                CubicKeyframe(1.08, duration: 0.14)
                SpringKeyframe(1, duration: 0.45, spring: .bouncy)
            }
            KeyframeTrack(\.width) {
                CubicKeyframe(1.10, duration: 0.10)
                CubicKeyframe(0.95, duration: 0.14)
                SpringKeyframe(1, duration: 0.45, spring: .bouncy)
            }
            KeyframeTrack(\.lift) {
                CubicKeyframe(0, duration: 0.10)
                // A peeking cat has its paws on a ledge, so it stays put.
                CubicKeyframe(pose == .peek ? 0 : -10, duration: 0.14)
                SpringKeyframe(0, duration: 0.45, spring: .bouncy)
            }
        }
        .scaleEffect(y: hasArrived || reduceMotion ? 1 : 0.1, anchor: .bottom)
        .onAppear {
            withAnimation(.spring(duration: 0.55, bounce: 0.4).delay(0.15)) { hasArrived = true }
        }
        .onTapGesture { if !reduceMotion { pokes += 1 } }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: pokes)
        .accessibilityHidden(true)
    }

    private struct Hop {
        var width: CGFloat = 1
        var height: CGFloat = 1
        var lift: CGFloat = 0
    }

    private func drawing(isBlinking: Bool) -> some View {
        Image(image(isBlinking: isBlinking))
            .resizable()
            .scaledToFit()
    }

    private func image(isBlinking: Bool) -> ImageResource {
        switch pose {
        case .sit: isBlinking ? .Cat.sitBlink : .Cat.sit
        case .peek: isBlinking ? .Cat.peekBlink : .Cat.peek
        case .sleep: .Cat.sitBlink
        }
    }

    private func breath(at time: TimeInterval) -> CGFloat {
        // Sleeping is slower and deeper.
        pose == .sleep ? 1 + 0.022 * sin(time * 1.3) : 1 + 0.012 * sin(time * 2)
    }

    /// One blink every few seconds, with a quick double now and then.
    private func isBlinking(at time: TimeInterval) -> Bool {
        let beat = time.truncatingRemainder(dividingBy: 11)
        return [2.0, 6.4, 6.75].contains { ($0..<$0 + 0.14).contains(beat) }
    }
}
