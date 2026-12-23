import DaijinCore
import SwiftUI

struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var deciding: ReviewItem?

    var body: some View {
        NavigationStack {
            Page {
                ForEach(model.reviewItems) { item in
                    Button { deciding = item } label: { ReviewRow(item: item) }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("review-item")
                }
            }
            .animation(.default, value: model.reviewItems)
            .overlay {
                if model.reviewItems.isEmpty {
                    VStack(spacing: Space.medium) {
                        CatView(pose: .sleep).frame(width: 156)
                        Text("All sorted").foregroundStyle(Color.secondaryInk)
                    }
                }
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .marksSample(model.isDemo)
            .ledgerBottomBar(showsAdd: false)
            .sheet(item: $deciding) { item in
                switch item {
                case .unknownMerchant(let group):
                    CategoryDecisionSheet(rows: group.rows, suggestion: group.suggestedCategoryID)
                case .unidentifiedPayment(let row):
                    PaymentDecisionSheet(row: row)
                case .possibleDuplicate(let pair):
                    DuplicateDecisionSheet(pair: pair)
                }
            }
        }
    }
}

private struct ReviewRow: View {
    var item: ReviewItem
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        layout {
            Image(systemName: symbol)
                .frame(minWidth: 28, alignment: typeSize.isAccessibilitySize ? .leading : .center)
                .accessibilityHidden(true)
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            AmountText(money: item.atStake).foregroundStyle(Color.secondaryInk)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(question)
    }

    private var symbol: String {
        switch item {
        case .unknownMerchant: "storefront"
        case .unidentifiedPayment: "person"
        case .possibleDuplicate: "square.on.square"
        }
    }

    private var title: String {
        switch item {
        case .unknownMerchant(let group): group.name
        case .unidentifiedPayment(let row): row.entry.merchantName
        case .possibleDuplicate(let pair): "\(pair.kept.entry.merchantName), twice?"
        }
    }

    private var question: String {
        switch item {
        case .unknownMerchant(let group):
            group.rows.count == 1 ? "1 purchase needs a category" : "\(group.rows.count) purchases need a category"
        case .unidentifiedPayment: "Spending, or a transfer of your own?"
        case .possibleDuplicate: "Two records with the same amount, close together"
        }
    }
}
