import DaijinCore
import SwiftUI

/// Every category at once, so choosing one never needs a second screen.
struct CategoryGrid: View {
    @Binding var selection: SpendingCategory.ID?
    /// Ringed, but not selected, until the user agrees.
    var suggestion: SpendingCategory.ID?
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .subheadline) private var minimumWidth: CGFloat = 80
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 48

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), alignment: .top)], spacing: Space.medium) {
            ForEach(model.categories) { category in
                let isSelected = selection == category.id
                Button {
                    selection = category.id
                } label: {
                    VStack(spacing: Space.half) {
                        Image(systemName: category.outline)
                            .foregroundStyle(isSelected ? Color.ground : Color.primary)
                            .frame(width: circle, height: circle)
                            .background(isSelected ? Color.primary : Color.clear, in: .circle)
                            .overlay {
                                if suggestion == category.id, !isSelected {
                                    Circle().strokeBorder(Color.primary, lineWidth: 1)
                                }
                            }
                        Text(category.name)
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.name)
                .accessibilityHint(suggestion == category.id && !isSelected ? "Suggested" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
