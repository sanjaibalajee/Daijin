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
                case .alertsToCheck, .unmatchedTaps:
                    AlertsDecisionSheet(item: item)
                case .declined(let row):
                    DeclineDecisionSheet(row: row)
                case .draft(let draft):
                    DraftDecisionSheet(draft: draft)
                case .unknownAccount(let group):
                    AccountDecisionSheet(group: group)
                case .statementRow(let question):
                    StatementRowSheet(question: question)
                case .possibleTransfer(let pair):
                    TransferDecisionSheet(pair: pair)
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
            if item.isMissingAmount {
                Text("No amount").foregroundStyle(Color.secondaryInk)
            } else {
                AmountText(money: item.atStake).foregroundStyle(Color.secondaryInk)
            }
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
        case .alertsToCheck(let group): StatementLayout(version: group.parserVersion) != nil ? "doc.text" : group.rows.contains { $0.sources == [.wallet] } ? "wave.3.right" : "envelope"
        case .statementRow: "doc.text"
        case .possibleTransfer: "arrow.left.arrow.right"
        case .unknownAccount: "creditcard"
        case .draft, .unmatchedTaps, .declined: "wave.3.right"
        }
    }

    private var title: String {
        switch item {
        case .unknownMerchant(let group): group.name
        case .unidentifiedPayment(let row): row.entry.merchantName
        case .possibleDuplicate(let pair): "\(pair.kept.entry.merchantName), twice?"
        case .alertsToCheck(let group): group.title
        case .unknownAccount(let group): group.hint.title
        case .declined(let row): row.entry.merchantName
        case .statementRow(let question): question.candidate.merchantText
        case .possibleTransfer(let pair): pair.bank.entry.merchantName
        case .draft(let draft): draft.merchantText.isEmpty ? "Apple Pay tap" : draft.merchantText
        case .unmatchedTaps(let group): group.rows.count == 1 ? group.rows[0].entry.merchantName : "Apple Pay taps"
        }
    }

    private var question: String {
        switch item {
        case .unknownMerchant(let group):
            group.rows.count == 1 ? "1 purchase needs a category" : "\(group.rows.count) purchases need a category"
        case .unidentifiedPayment: "Spending, or a transfer of your own?"
        case .possibleDuplicate: "Two records with the same amount, close together"
        case .alertsToCheck(let group):
            group.rows.count == 1 ? "Check that Daijin read 1 payment correctly" : "Check that Daijin read \(group.rows.count) payments correctly"
        case .draft: "Tap to add how much it was"
        case .declined: "The bank says this was declined"
        case .statementRow: "A statement row that may be a purchase you already have"
        case .possibleTransfer: "Did this pay your card?"
        case .unmatchedTaps(let group):
            group.rows.count == 1 ? "No bank has confirmed this tap" : "No bank has confirmed these \(group.rows.count) taps"
        case .unknownAccount(let group):
            group.payments.count == 1 ? "1 payment needs an account" : "\(group.payments.count) payments need an account"
        }
    }
}
