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
    static let fade = Animation.easeOut(duration: fadeSeconds)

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
    static let fadeDuration: Duration = .seconds(fadeSeconds)
    fileprivate static let fadeSeconds = 0.2
}

/// What the hand feels. Always through `sensoryFeedback`.
enum Haptic {
    /// One of the kinds below. A type of its own, so that every one of them
    /// goes through the `sensoryFeedback` that asks `isOn`.
    struct Feel {
        fileprivate var feedback: SensoryFeedback
        fileprivate init(_ feedback: SensoryFeedback) { self.feedback = feedback }
        fileprivate var now: SensoryFeedback? { Haptic.isOn ? feedback : nil }
    }

    /// Switched off in Settings. Set by `Preferences`.
    static var isOn = true

    /// A pin, a period or a day on a chart was picked.
    static var selection: Feel { Feel(.selection) }
    /// The shutter, once the photo is taken.
    static var shutter: Feel { Feel(.impact(weight: .medium)) }
    /// A stamp touches down.
    static var stamp: Feel { Feel(.impact(flexibility: .rigid)) }
    /// The cat lands or is poked.
    static var cat: Feel { Feel(.impact(flexibility: .soft)) }
    /// A photo let go of comes to rest.
    static var settled: Feel { Feel(.impact(flexibility: .soft, intensity: 0.6)) }
    static var saved: Feel { Feel(.success) }
    /// A save that didn't happen.
    static var failed: Feel { Feel(.error) }
}

extension View {
    /// Felt when `trigger` changes, unless the user switched that off.
    func sensoryFeedback(_ feel: Haptic.Feel, trigger: some Equatable) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in feel.now }
    }

    func sensoryFeedback<Value: Equatable>(
        _ feel: Haptic.Feel, trigger: Value, condition: @escaping (_ old: Value, _ new: Value) -> Bool
    ) -> some View {
        sensoryFeedback(trigger: trigger) { condition($0, $1) ? feel.now : nil }
    }

    /// Animates changes of `value` with a token, or with `fade` under Reduce Motion.
    func motion(_ token: Animation, value: some Equatable) -> some View {
        modifier(TokenMotion(token: token, value: value))
    }

    /// Animates changes of `value` along with whatever movement brings them,
    /// such as another month coming in, and with the token when nothing does.
    func joinsMotion(_ token: Animation, value: some Equatable) -> some View {
        modifier(JoinedMotion(token: token, value: value))
    }

    /// One symbol turns into another when `value` changes, such as a bookmark
    /// that fills. Under Reduce Motion they cross-fade.
    func swapsSymbol(_ value: some Equatable) -> some View {
        modifier(SymbolSwap(value: value))
    }

    /// For a page that is blank until it has read its rows: they come in
    /// softly and all together. Only the opacity moves, never a row or a figure.
    func fadesIn(once isLoaded: Bool) -> some View {
        animation(Motion.fade) { $0.opacity(isLoaded ? 1 : 0) }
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

private struct JoinedMotion<Value: Equatable>: ViewModifier {
    var token: Animation
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction(value: value) { change in
            if change.animation == nil, !change.disablesAnimations { change.animation = Motion.gentle(token, reduceMotion: reduceMotion) }
        }
    }
}

private struct SymbolSwap<Value: Equatable>: ViewModifier {
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .motion(Motion.quick, value: value)
    }
}

private struct RollingDigits<Value: Equatable>: ViewModifier {
    var value: Value
    var direction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(transition)
            .joinsMotion(Motion.quick, value: value)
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
            LinearKeyframe(1, duration: Motion.fadeSeconds, timingCurve: .easeOut)
        }
    }
}
