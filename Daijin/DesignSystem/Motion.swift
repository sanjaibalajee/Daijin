import SwiftUI
import UIKit

/// The only curves in Daijin. Under Reduce Motion each one becomes `fade`:
/// `motion(_:value:)` and `Motion.gentle` see to that, so use them and never a
/// bare `.animation` or `withAnimation`.
///
/// Never animated: totals when they first show, rows while scrolling, tab
/// changes, the map while a finger is on it. Nothing loops but the cat.
enum Motion {
    /// Presses, selection, the toast, digits.
    static let quick = Animation.snappy(duration: 0.25)
    /// Things that travel: the map's camera, layout, a photo.
    static let move = Animation.smooth(duration: 0.4)
    /// Things that land: a pin, a stamp, the cat.
    static let arrive = Animation.spring(duration: 0.5, bounce: 0.25)
    /// Opacity, and everything under Reduce Motion.
    static let fade = Animation.easeOut(duration: 0.2)

    /// `arrive` for a keyframe track.
    static let landing = Spring(duration: 0.5, bounce: 0.25)

    /// The curve to hand `withAnimation`: the token, or `fade` when the user
    /// asked for less movement.
    static func gentle(_ token: Animation, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) -> Animation {
        reduceMotion ? fade : token
    }

    /// The same tokens for UIKit views, such as the pins on the map.
    static func animate(_ token: Animation, _ changes: @escaping () -> Void, completion: (() -> Void)? = nil) {
        UIView.animate(gentle(token), changes: changes, completion: completion)
    }

    /// How long `fade` takes, for a step that has to wait for one.
    static let fadeDuration: Duration = .milliseconds(200)
}

/// What the hand feels. Always through `sensoryFeedback`.
enum Haptic {
    /// A pin, a period or a day on a chart was picked.
    static var selection: SensoryFeedback { .selection }
    /// The shutter, once the photo is taken.
    static var shutter: SensoryFeedback { .impact(weight: .medium) }
    /// A stamp touches down.
    static var stamp: SensoryFeedback { .impact(flexibility: .rigid) }
    /// The cat lands or is poked.
    static var cat: SensoryFeedback { .impact(flexibility: .soft) }
    static var saved: SensoryFeedback { .success }
    /// A save that didn't happen.
    static var failed: SensoryFeedback { .error }
}

extension View {
    /// Animates changes of `value` with a token, or with `fade` under Reduce Motion.
    func motion(_ token: Animation, value: some Equatable) -> some View {
        modifier(TokenMotion(token: token, value: value))
    }

    /// Digits roll when `value` changes, and cross-fade under Reduce Motion. A
    /// figure that first shows just stands there.
    func rollsDigits(_ value: some Equatable) -> some View {
        modifier(RollingDigits(value: value, direction: nil))
    }

    /// The same, rolling up when `amount` grows and down when it shrinks.
    func rollsDigits(_ value: some Equatable, towards amount: Double) -> some View {
        modifier(RollingDigits(value: value, direction: amount))
    }

    /// Fades in whenever `value` changes, for content that is replaced as a
    /// whole. It stands there from the start when it first shows.
    func fadesIn(on value: some Equatable & SendableMetatype) -> some View {
        modifier(FadesIn(value: value))
    }

    /// Fades in and out when it comes and goes.
    func fades() -> some View { transition(.opacity) }
}

private struct TokenMotion<Value: Equatable>: ViewModifier {
    var token: Animation
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.gentle(token, reduceMotion: reduceMotion), value: value)
    }
}

private struct RollingDigits<Value: Equatable>: ViewModifier {
    var value: Value
    var direction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(transition)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: value)
    }

    private var transition: ContentTransition {
        if reduceMotion { return .opacity }
        return direction.map { .numericText(value: $0) } ?? .numericText()
    }
}

private struct FadesIn<Value: Equatable & SendableMetatype>: ViewModifier {
    var value: Value

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: value) { content, opacity in
            content.opacity(opacity)
        } keyframes: { _ in
            MoveKeyframe(0)
            LinearKeyframe(1, duration: 0.25, timingCurve: .easeOut)
        }
    }
}
