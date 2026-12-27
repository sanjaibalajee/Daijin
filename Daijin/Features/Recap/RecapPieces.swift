import DaijinCore
import SwiftUI

/// A page's content, leading and in the middle of its height.
struct RecapLayout<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// "9 visits": the number in ink, the word in gray. The number rolls in once,
/// when its page first comes in front, and stands still under Reduce Motion.
struct RecapFigure: View {
    var number: Int
    var noun: String
    var isSeen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = isSeen || reduceMotion ? number : 0
        Text("\(Text(shown, format: .number).foregroundStyle(Color.primary)) \(number == 1 ? noun : noun + "s")")
            .type(.display)
            .foregroundStyle(Color.secondaryInk)
            .monospacedDigit()
            .rollsDigits(shown, towards: Double(shown))
            .shrinksToFit(.display, lines: 2)
            .accessibilityLabel(RecapMonth.count(number, noun))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A page's headline that isn't a count.
struct RecapHeadline: View {
    var text: String

    var body: some View {
        Text(text).type(.display).shrinksToFit(.display, lines: 2).accessibilityAddTraits(.isHeader)
    }
}

/// Up to eight rows, and no more than the page has room for. What is left out
/// is counted under them.
struct FittingRows<Item: Identifiable, Line: View>: View {
    var items: [Item]
    @ViewBuilder var row: (Item) -> Line
    @Environment(\.dynamicTypeSize) private var typeSize

    private var most: Int { min(items.count, 8) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The page grows instead.
                rows(most)
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach(Array((1...max(most, 1)).reversed()), id: \.self) { rows($0) }
                }
            }
        }
        // Words that end at the margin keep clear of the marks in it.
        .padding(.trailing, Space.row)
    }

    private func rows(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.prefix(count)) { row($0) }
            if items.count > count {
                Text("\(items.count - count) more").type(.sub).monospacedDigit().frame(minHeight: Row.height)
            }
        }
    }
}

// MARK: - A stamp landing

extension View {
    /// Pressed on once, when its page first comes in front: a little large and
    /// askew, then flat. Under Reduce Motion it only fades in.
    func lands(_ hasLanded: Bool, after index: Int) -> some View {
        modifier(Landing(hasLanded: hasLanded, index: index))
    }
}

private struct Landing: ViewModifier {
    var hasLanded: Bool
    var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Press {
        var scale: CGFloat = 1
        var turn: Double = 0
    }

    /// One after the other, and all down within the time a sequence may take.
    private var wait: Double { min(Double(index) * 0.06, 0.24) }

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: Press(), trigger: hasLanded && !reduceMotion) { view, press in
                view.scaleEffect(press.scale).rotationEffect(.degrees(press.turn))
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.4, duration: 0.01 + wait)
                    SpringKeyframe(1, duration: 0.35, spring: Motion.landing)
                }
                KeyframeTrack(\.turn) {
                    LinearKeyframe(-8, duration: 0.01 + wait)
                    SpringKeyframe(0, duration: 0.35, spring: Motion.landing)
                }
            }
            .opacity(hasLanded ? 1 : 0)
            .animation(Motion.gentle(Motion.fade, reduceMotion: reduceMotion).delay(reduceMotion ? 0 : wait), value: hasLanded)
    }
}
