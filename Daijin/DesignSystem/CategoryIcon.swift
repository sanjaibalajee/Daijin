import DaijinCore
import SwiftUI

/// A thin outline icon for a category, or for a movement that has none.
struct CategoryIcon: View {
    var symbol: String
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 28

    init(row: EntryRow) {
        if let category = row.category {
            symbol = category.outline
            return
        }
        symbol = switch row.entry.kind {
        case .cardRepayment: "creditcard"
        case .ownTransfer: "arrow.left.arrow.right"
        case .income: "arrow.down.left"
        case .unresolved: "person"
        case .purchase, .fee, .refund: "circle.dashed"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .frame(width: width)
            .accessibilityHidden(true)
    }
}
