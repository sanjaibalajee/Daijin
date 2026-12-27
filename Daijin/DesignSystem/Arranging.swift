import SwiftUI

/// A name and, at the end of its line, a few words such as the time. Where the
/// two don't fit on one line the name has the whole width and the words go
/// under it, so a long name never wraps in half a line beside them. It works by
/// the words alone: large text and a narrow iPhone need nothing of their own.
nonisolated struct NameThenTime: Layout {
    /// Between the two on one line.
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        guard subviews.count > 1 else { return subviews.first?.sizeThatFits(.init(width: width, height: nil)) ?? .zero }
        if isOneLine(in: width, subviews) {
            let line = line(subviews)
            return CGSize(width: width ?? line.width, height: line.height)
        }
        let sizes = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)) }
        return CGSize(width: width ?? sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count > 1, isOneLine(in: bounds.width, subviews) else {
            var top = bounds.minY
            for view in subviews {
                let size = ProposedViewSize(width: bounds.width, height: nil)
                view.place(at: CGPoint(x: bounds.minX, y: top), proposal: size)
                top += view.sizeThatFits(size).height
            }
            return
        }
        let line = line(subviews)
        for (index, view) in subviews.enumerated() {
            let own = view.dimensions(in: .unspecified)
            let x = index == 0 ? bounds.minX : bounds.maxX - own.width
            view.place(at: CGPoint(x: x, y: bounds.minY + line.ascent - own[.firstTextBaseline]), proposal: .init(width: own.width, height: own.height))
        }
    }

    /// An icon beside the pair stands on the line of the name.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard guide == .firstTextBaseline, let name = subviews.first else { return nil }
        if subviews.count > 1, isOneLine(in: bounds.width, subviews) { return bounds.minY + line(subviews).ascent }
        return bounds.minY + name.dimensions(in: .init(width: bounds.width, height: nil))[.firstTextBaseline]
    }

    private func isOneLine(in width: CGFloat?, _ subviews: Subviews) -> Bool {
        guard let width else { return true }
        // A hair of tolerance: the width offered is rounded to the screen's pixels.
        return line(subviews).width <= width + 0.5
    }

    private func line(_ subviews: Subviews) -> (width: CGFloat, height: CGFloat, ascent: CGFloat) {
        let all = subviews.map { $0.dimensions(in: .unspecified) }
        let ascent = all.map { $0[.firstTextBaseline] }.max() ?? 0
        let descent = all.map { $0.height - $0[.firstTextBaseline] }.max() ?? 0
        return (all.map(\.width).reduce(0, +) + spacing * CGFloat(all.count - 1), ascent + descent, ascent)
    }
}

/// Short lines side by side, and on a new row once a row is full.
nonisolated struct WrappingRow: Layout {
    var spacing: CGFloat = 24

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(in: width, subviews)
        let widest = rows.map { row in row.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
        return CGSize(width: min(widest, width), height: rows.map(height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var top = bounds.minY
        for row in rows(in: bounds.width, subviews) {
            let height = height(row)
            var x = bounds.minX
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: top + height / 2), anchor: .leading, proposal: .init(item.size))
                x += item.size.width + spacing
            }
            top += height
        }
    }

    private struct Item {
        var index: Int
        var size: CGSize
    }

    private func height(_ row: [Item]) -> CGFloat { row.map(\.size.height).max() ?? 0 }

    private func rows(in width: CGFloat, _ subviews: Subviews) -> [[Item]] {
        var rows: [[Item]] = [], used: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            // Wider than the page by itself: it wraps inside.
            if size.width > width { size = view.sizeThatFits(.init(width: width, height: nil)) }
            if rows.isEmpty || used + spacing + size.width > width + 0.5 {
                rows.append([])
                used = size.width
            } else {
                used += spacing + size.width
            }
            rows[rows.count - 1].append(Item(index: index, size: size))
        }
        return rows
    }
}

/// A page of a few things in the middle of the screen. Where they are taller
/// than it, in large text or on a small iPhone, it scrolls from the top and
/// nothing is cut.
struct CenteredPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                content
                    // A little above the middle, where the eye takes it for the middle.
                    .frame(maxWidth: .infinity, minHeight: screen.size.height * 0.9)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension View {
    /// For a page of photos: they pass behind the page's own light under the
    /// bar, and never behind its buttons. The same tint as `pageGround`.
    func clearsBar(_ tint: Tint? = nil) -> some View { modifier(ClearsBar(tint: tint)) }
}

private struct ClearsBar: ViewModifier {
    var tint: Tint?
    @Environment(\.pageTint) private var pageTint

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GeometryReader { page in
                let bar = page.safeAreaInsets.top
                // The very light behind the page, cut to the bar, so no edge shows.
                Color.clear
                    .frame(height: bar)
                    .overlay(alignment: .top) { Glow(tint ?? pageTint).frame(height: max(bar, 380)) }
                    .clipped()
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .offset(y: -bar)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
