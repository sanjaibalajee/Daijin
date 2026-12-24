import SwiftUI

/// A scrolling page whose rows sit straight on the background: no cards, no
/// dividers, only space.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Space.large, bottom: 0, trailing: Space.large))
                .listRowSeparator(.hidden)
                .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.ground)
        .environment(\.defaultMinListRowHeight, 52)
    }
}

/// Separates two groups on a `Page`.
struct Gap: View {
    var body: some View {
        Color.clear.frame(height: Space.small).accessibilityHidden(true)
    }
}

/// A name on the left and its figure on the right.
struct FigureRow: View {
    var name: String
    var figure: String
    var symbol: String?
    /// Leads the row, like the icon of an entry.
    var icon: String?
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            HStack(spacing: Space.medium) {
                if let icon { Image(systemName: icon).frame(width: iconWidth).accessibilityHidden(true) }
                Text(name)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: Space.medium) }
            HStack(spacing: Space.half) {
                if let symbol { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                Text(figure)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            }
            .foregroundStyle(Color.secondaryInk)
        }
        .multilineTextAlignment(.leading)
        // Stacked lines need air to read as one row.
        .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(.rect)
    }
}

extension View {
    /// Marks every screen of the sample, so it can't pass for real spending.
    func marksSample(_ isDemo: Bool) -> some View {
        toolbar {
            if isDemo {
                ToolbarItem(placement: .topBarLeading) {
                    Text("Sample")
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize()
                        .padding(.horizontal, Space.small)
                        .accessibilityLabel("Sample data")
                        .accessibilityIdentifier("sample-mark")
                }
            }
        }
    }
}
