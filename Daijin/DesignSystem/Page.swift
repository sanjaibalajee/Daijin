import SwiftUI

/// A scrolling page whose rows sit straight on the background: no cards, no
/// dividers, only space.
struct Page<Content: View>: View {
    /// Every row here is `Row.height` tall by itself, so a `Gap` may be as small as
    /// it asks to be. Otherwise the list makes it as tall as a row.
    var rowsSetHeight = false
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
                .listRowSeparator(.hidden)
                .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .pageGround()
        .environment(\.defaultMinListRowHeight, rowsSetHeight ? Space.large : Row.height)
    }
}

/// Separates two groups on a `Page`.
struct Gap: View {
    var body: some View {
        Color.clear.frame(height: Space.large).accessibilityHidden(true)
    }
}

/// A name on the left and its figure on the right.
struct FigureRow: View {
    var name: String
    var figure: String
    var symbol: String?
    /// Leads the row, like the icon of an entry.
    var icon: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let outer = AnyLayout(HStackLayout(alignment: isLarge ? .firstTextBaseline : .center, spacing: Space.medium))
        // The figure goes under the name when both are large, never under the icon.
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: 0))
        outer {
            if let icon { IconSlot(icon) }
            layout {
                Text(name)
                if !isLarge { Spacer(minLength: Space.medium) }
                HStack(spacing: Space.half) {
                    if let symbol { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                    Text(figure)
                        .monospacedDigit()
                        .rollsDigits(figure)
                        .multilineTextAlignment(isLarge ? .leading : .trailing)
                }
                .foregroundStyle(Color.secondaryInk)
            }
        }
        .multilineTextAlignment(.leading)
        // Stacked lines need air to read as one row.
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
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
