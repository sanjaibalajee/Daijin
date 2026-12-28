import DaijinCore
import SwiftUI

/// The colors that mean something, taken from the cat's own drawings. Each has a
/// value for paper and one for the dark, and reads at 4.5 to 1 on both.
///
/// Persimmon is the app itself: the one main action, today, the cat. The others
/// say what kind of thing it is, and never alone: a symbol or a word stands beside.
enum Tint: String, CaseIterable, Sendable {
    case persimmon, honey, leaf, sea, rose, iris, stone

    var color: Color {
        switch self {
        case .persimmon: .persimmon
        case .honey: .tintHoney
        case .leaf: .tintLeaf
        case .sea: .tintSea
        case .rose: .tintRose
        case .iris: .tintIris
        case .stone: .tintStone
        }
    }

    /// Behind a symbol or a few words in `color`.
    var soft: Color { color.opacity(0.17) }

    /// Words and symbols on `color` itself.
    var ink: Color { self == .persimmon ? .onAccent : .ground }

    /// Always the same one for the same text, on every phone and at every launch.
    init(for key: String, among tints: [Tint] = [.honey, .leaf, .sea, .rose, .iris, .persimmon]) {
        let sum = key.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1.value) }
        self = tints[Int(sum % UInt64(tints.count))]
    }
}

extension SpendingCategory {
    /// Kinds that belong together share one, so the page has six colors and not twelve.
    var tint: Tint { Self.tint(of: id) }

    static func tint(of id: ID?) -> Tint {
        switch id {
        case foodDelivery, cafes: .honey
        case groceries, health: .leaf
        case transport, travel: .sea
        case shopping, entertainment: .rose
        case bills, home: .iris
        default: .stone
        }
    }
}

extension PlaceCategory {
    var tint: Tint {
        switch self {
        case .cafe, .bakery: .honey
        case .restaurant: .leaf
        case .dessert: .rose
        case .bar, .brewery: .iris
        case .other: .stone
        }
    }
}

extension StampArt {
    /// The pad it was pressed on.
    var ink: Tint {
        switch self {
        case .first, .rajyotsava, .pongal: .persimmon
        case .regular, .restaurant, .hills, .mysuru: .leaf
        case .coffee, .bakery, .mango, .oldTown, .hyderabad: .honey
        case .dessert, .goa, .bengaluru: .rose
        case .rain, .coast, .chennai, .kochi, .pondicherry: .sea
        case .night, .margazhi, .mumbai, .city: .iris
        }
    }
}

// MARK: - The light on a page

private struct PageTintKey: EnvironmentKey { static let defaultValue = Tint.persimmon }

extension EnvironmentValues {
    /// Whose light falls on the page: each tab has its own, and what opens from it keeps it.
    var pageTint: Tint {
        get { self[PageTintKey.self] }
        set { self[PageTintKey.self] = newValue }
    }
}

extension View {
    /// The ground of a whole page: paper, or the dark, with a little light at the top
    /// that gives the glass above it something to bend.
    func pageGround(_ tint: Tint? = nil) -> some View { modifier(PageGround(tint: tint)) }
}

private struct PageGround: ViewModifier {
    var tint: Tint?
    @Environment(\.pageTint) private var pageTint

    func body(content: Content) -> some View {
        content.background { Glow(tint ?? pageTint).ignoresSafeArea() }.softBar().overlay { BarFade() }
    }
}

/// Rows and photos that scroll under the tab bar fade into the page there. The
/// glass would bend them, and words can't be read through that. It is as tall as
/// whatever stands at the bottom, so it shrinks with the bar, and it is not there
/// at all above the home indicator alone, where a button may stand.
private struct BarFade: View {
    /// Taller than the home indicator's strip on any iPhone.
    private static let least: CGFloat = 50
    /// How far above the bar it begins.
    private static let lead: CGFloat = 22

    var body: some View {
        GeometryReader { space in
            let bar = space.safeAreaInsets.bottom, height = bar + Self.lead
            // Half gone where the bar begins: its edge bends what is behind it most.
            let edge = Self.lead / height
            LinearGradient(
                stops: [
                    .init(color: Color.ground.opacity(0), location: 0),
                    .init(color: Color.ground.opacity(0.55), location: edge),
                    .init(color: Color.ground.opacity(0.93), location: edge + (1 - edge) * 0.22),
                    .init(color: Color.ground.opacity(0.97), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .opacity(bar < Self.least ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// What scrolls under the bar fades away. By itself iOS may draw a band there
    /// with an edge, right across a photo or a card.
    @ViewBuilder
    func softBar() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }
}

/// Two soft lights at the head of a page. It stands still and never reaches the rows
/// that are read, and is plain ground for whoever asked for more contrast.
struct Glow: View {
    var tint: Tint
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency

    init(_ tint: Tint) { self.tint = tint }

    var body: some View {
        Color.ground.overlay(alignment: .top) {
            if contrast == .standard, !reducesTransparency {
                let strength = scheme == .dark ? 0.30 : 0.24
                ZStack {
                    RadialGradient(
                        colors: [tint.color.opacity(strength), tint.color.opacity(0)],
                        center: UnitPoint(x: 0.12, y: 0), startRadius: 0, endRadius: 330
                    )
                    RadialGradient(
                        colors: [second.color.opacity(strength * 0.7), second.color.opacity(0)],
                        center: UnitPoint(x: 0.98, y: 0.08), startRadius: 0, endRadius: 270
                    )
                }
                .frame(height: 380)
                .mask { LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom) }
            }
        }
        .accessibilityHidden(true)
    }

    /// What stands beside the first one, so the light has a little life in it.
    private var second: Tint {
        switch tint {
        case .persimmon: .honey
        case .honey: .rose
        case .leaf: .sea
        case .sea: .iris
        case .rose: .persimmon
        case .iris: .rose
        case .stone: .stone
        }
    }
}
