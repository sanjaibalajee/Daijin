import DaijinCore
import SwiftUI

/// A category's symbol in its color, or a gray one for a movement that has none.
struct CategoryIcon: View {
    var symbol: String
    var tint: Tint

    init(row: EntryRow) {
        if let category = row.category {
            symbol = category.outline
            tint = category.tint
            return
        }
        tint = .stone
        symbol = switch row.entry.kind {
        case .cardRepayment: "creditcard"
        case .ownTransfer: "arrow.left.arrow.right"
        case .income: "arrow.down.left"
        case .unresolved: "person"
        case .purchase, .fee, .refund: "circle.dashed"
        }
    }

    var body: some View {
        IconSlot(symbol, tint: tint)
    }
}
