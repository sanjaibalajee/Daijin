import DaijinCore
import SwiftUI

/// Every category at once, so choosing one never needs a second screen.
struct CategoryGrid: View {
    @Binding var selection: SpendingCategory.ID?
    /// Ringed, but not selected, until the user agrees.
    var suggestion: SpendingCategory.ID?
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .subheadline) private var minimumWidth: CGFloat = 80

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), alignment: .top)], spacing: Space.medium) {
            ForEach(model.categories) { category in
                let isSelected = selection == category.id
                Button {
                    selection = category.id
                } label: {
                    CategorySticker(category: category, isSelected: isSelected, isSuggested: suggestion == category.id)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.name)
                .accessibilityHint(suggestion == category.id && !isSelected ? "Suggested" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: selection)
    }
}

/// One category as something to tap: its symbol on a soft round of its color, and
/// on the full color with a check once it is chosen.
struct CategorySticker: View {
    var category: SpendingCategory
    var isSelected: Bool
    /// Ringed until the user agrees.
    var isSuggested = false
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 48

    var body: some View {
        VStack(spacing: Space.half) {
            Image(systemName: category.outline)
                .foregroundStyle(isSelected ? category.tint.ink : category.tint.color)
                .frame(width: circle, height: circle)
                .background(isSelected ? category.tint.color : category.tint.soft, in: .circle)
                .overlay { if isSuggested, !isSelected { Circle().strokeBorder(category.tint.color, lineWidth: 1.5) } }
                .overlay(alignment: .topTrailing) {
                    // Never by its fill alone.
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.ground, Color.primary)
                            .font(TextRole.sub.font)
                    }
                }
            Text(category.name)
                .font(TextRole.sub.font)
                .multilineTextAlignment(.center)
                .shrinksToFit(.sub, lines: 2)
        }
        .motion(Motion.quick, value: isSelected)
    }
}
