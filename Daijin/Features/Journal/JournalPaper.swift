import DaijinCore
import SwiftUI

// What the Journal is made of: photos on paper, pages that turn, and the cat
// with something to say about the month.

/// A print lying on the page: the photo with a rim of paper, and what it opens
/// written under it. Nothing is drawn on the photo.
struct PaperPrint: View {
    var title: String
    var detail: String
    var moment: Moment?
    /// Pressed on the corner of the paper.
    var stamp: StampArt?
    /// Its place in the row, so that no two lie the same way.
    var index = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 104

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Group {
                if let moment {
                    MomentPhoto(moment: moment, place: title, radius: Radius.small)
                } else {
                    Color.surfaceRaised.aspectRatio(3 / 4, contentMode: .fit).clipShape(.rect(cornerRadius: Radius.small, style: .continuous))
                }
            }
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: Space.half) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).type(.stamp)
                    Text(detail).font(.footnote).foregroundStyle(Color.secondaryInk)
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let stamp, !typeSize.isAccessibilitySize {
                    InkStamp(art: stamp, width: 26, isPlain: true).rotationEffect(.degrees(-10))
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(Space.small)
        .frame(width: min(width, 176) + Space.small * 2)
        .background(Color.paper, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous).strokeBorder(Color.secondaryInk.opacity(0.14)) }
        .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
        .rotationEffect(.degrees([-1.6, 1.2, -0.8, 1.7][index % 4]))
        .contentShape(.rect)
    }
}

extension Color {
    /// Paper on the page: white by day, a lighter dark at night.
    static let paper = Color(uiColor: .secondarySystemGroupedBackground)
}

/// A stamp in its own ink, with light on it that moves as the phone does.
struct InkStamp: View {
    var art: StampArt
    var width: CGFloat = 104
    /// Too small for a round of its own, or on paper already.
    var isPlain = false

    var body: some View {
        let drawing = art.image.resizable().scaledToFit().foregroundStyle(art.ink.color).frame(maxWidth: width)
        if isPlain {
            drawing.accessibilityHidden(true)
        } else {
            drawing
                .background { Circle().fill(art.ink.soft.gradient) }
                .sheen(in: .circle, strength: 0.7)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Turning the page

extension View {
    /// Another month swings open from the spine, from the side it lies on. Under
    /// Reduce Motion it fades in.
    ///
    /// - Parameter isBack: Towards earlier months.
    func turnsPage(on value: some Equatable & SendableMetatype, isBack: Bool) -> some View {
        modifier(PageTurn(value: value, isBack: isBack))
    }
}

private struct PageTurn<Value: Equatable & SendableMetatype>: ViewModifier {
    var value: Value
    var isBack: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Turn {
        var angle: Double = 0
        var opacity: Double = 1
    }

    func body(content: Content) -> some View {
        let start: Double = reduceMotion ? 0 : isBack ? -50 : 50
        content.keyframeAnimator(initialValue: Turn(), trigger: value) { page, turn in
            page
                .rotation3DEffect(.degrees(turn.angle), axis: (x: 0, y: 1, z: 0), anchor: isBack ? .topLeading : .topTrailing, perspective: 0.5)
                .opacity(turn.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                MoveKeyframe(start)
                SpringKeyframe(0, duration: 0.5, spring: Spring(duration: 0.45, bounce: 0.1))
            }
            KeyframeTrack(\.opacity) {
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.22, timingCurve: .easeOut)
            }
        }
    }
}

// MARK: - The cat's word on the month

/// What kind of month it was, in a few words of the cat's.
struct MonthMood: Equatable {
    var words: String
    var clip: CatMotion.Clip?
    var pose = CatArt.happy

    /// `nil` for too little to say anything about.
    init?(_ rows: [JournalRow], isAway: Bool) {
        guard rows.count > 1 else { return nil }
        let kinds = Dictionary(grouping: rows.compactMap(\.place?.category)) { $0 }.mapValues(\.count)
        let most = kinds.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }
        if isAway {
            words = "Out and about"
            clip = .walk
        } else if let most, most.value * 2 >= rows.count {
            switch most.key {
            case .cafe: (words, clip) = ("Mostly coffee", .sipCoffee)
            case .restaurant: (words, clip) = ("Well fed", .eat)
            case .bakery: (words, pose) = ("Crumbs everywhere", .cake)
            case .dessert: (words, pose) = ("A sweet one", .iceCream)
            case .bar, .brewery: (words, pose) = ("Out late", .juice)
            case .other: (words, clip) = ("Something new each time", .lookAround)
            }
        } else {
            words = "A bit of everything"
            clip = .dance
        }
    }
}

/// The cat, as the month left it.
struct MoodCat: View {
    var mood: MonthMood

    var body: some View {
        if let clip = mood.clip { CatMotion(clip) } else { CatView(pose: mood.pose) }
    }
}

/// The cat at the end of a month, with its word on it.
struct MonthMoodView: View {
    var mood: MonthMood

    var body: some View {
        VStack(spacing: Space.small) {
            MoodCat(mood: mood).frame(width: 116)
            Text(mood.words).type(.sub)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("journal-mood")
    }
}
