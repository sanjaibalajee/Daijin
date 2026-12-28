import SwiftUI

/// The six kinds of text, all SF Pro. No view chooses a font any other way.
enum TextRole {
    /// The Money total, and the amount being typed. 52 pt, growing with the text size up to 84.
    case hero
    /// A place's name, the Journal's month, a page's one headline.
    case display
    /// Sheet and capture titles.
    case title
    /// Everything else. Names add `.fontWeight(.semibold)`.
    case body
    /// Time, area, amount: the second line, in secondary ink.
    case sub
    /// Pin counts and labels on glass.
    case stamp

    /// The smallest text Daijin shows, in points.
    static let floor: CGFloat = 13

    /// `hero` is sized by `type(.hero)`, because it has a ceiling.
    var font: Font {
        switch self {
        case .hero: .system(size: Self.heroSize, weight: .semibold)
        case .display: .largeTitle.bold()
        case .title: .title2.weight(.semibold)
        case .body: .body
        case .sub: .subheadline
        case .stamp: .footnote.weight(.semibold)
        }
    }

    /// What Dynamic Type scales it with.
    fileprivate var style: Font.TextStyle {
        switch self {
        case .hero, .display: .largeTitle
        case .title: .title2
        case .body: .body
        case .sub: .subheadline
        case .stamp: .footnote
        }
    }

    /// The size at the standard text size, in points.
    fileprivate var size: CGFloat {
        switch self {
        case .hero: Self.heroSize
        case .display: 34
        case .title: 22
        case .body: 17
        case .sub: 15
        case .stamp: 13
        }
    }

    fileprivate static let heroSize: CGFloat = 52
    fileprivate static let heroCeiling: CGFloat = 84
}

extension View {
    /// Sets text in one of the six roles. `sub` comes in secondary ink; use
    /// `.font(TextRole.sub.font)` for that size in another ink.
    func type(_ role: TextRole) -> some View { modifier(TypeStyle(role: role)) }

    /// One line (or a few) that may shrink to fit, but never below 13 pt.
    func shrinksToFit(_ role: TextRole, lines: Int = 1) -> some View { modifier(ShrinksToFit(role: role, lines: lines)) }
}

private struct TypeStyle: ViewModifier {
    var role: TextRole
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = TextRole.heroSize

    func body(content: Content) -> some View {
        switch role {
        case .hero: content.font(.system(size: min(heroSize, TextRole.heroCeiling), weight: .semibold))
        case .display: content.font(role.font).tracking(-0.4)
        case .sub: content.font(role.font).foregroundStyle(Color.secondaryInk)
        case .title, .body, .stamp: content.font(role.font)
        }
    }
}

private struct ShrinksToFit: ViewModifier {
    var size: ScaledMetric<CGFloat>
    var lines: Int

    init(role: TextRole, lines: Int) {
        size = ScaledMetric(wrappedValue: role.size, relativeTo: role.style)
        self.lines = lines
    }

    func body(content: Content) -> some View {
        content.lineLimit(lines).minimumScaleFactor(min(1, TextRole.floor / size.wrappedValue))
    }
}

/// Short facts on one line, a dot between them. At the largest sizes the line
/// breaks anyway, so there each has its own and no dot is left hanging.
struct Facts: View {
    var parts: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ parts: [String?]) { self.parts = parts.compactMap { $0 }.filter { !$0.isEmpty } }

    var body: some View {
        if !parts.isEmpty {
            // The dot stays with the word before it, so no line begins with one.
            Text(parts.joined(separator: typeSize.isAccessibilitySize ? "\n" : "\u{00A0}· "))
                .accessibilityLabel(parts.joined(separator: typeSize.factSeparator))
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension DynamicTypeSize {
    var factSeparator: String { isAccessibilitySize ? "\n" : " · " }
}
