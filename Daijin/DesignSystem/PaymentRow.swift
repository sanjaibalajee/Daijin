import DaijinCore
import SwiftUI

/// A payment read from a source that isn't in the ledger yet. Laid out like
/// `EntryRowView`, so it looks the way it will once it is.
struct PaymentRow: View {
    var payment: ObservationCandidate
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        layout {
            Image(systemName: symbol)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Text(name).lineLimit(2)
                Text(payment.eventAt.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryInk)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AmountText(money: isArriving ? payment.amount : payment.amount.magnitude, showsPlusSign: isArriving)
                .foregroundStyle(isFailed || !payment.kind.isCategorizable ? Color.secondaryInk : Color.primary)
                .strikethrough(isFailed)
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenDetail)
    }

    /// Outgoing amounts read as plain prices; arriving money carries a plus.
    private var isArriving: Bool { payment.kind == .refund || payment.kind == .income }
    private var symbol: String {
        guard !isFailed else { return "xmark" }
        return switch payment.kind {
        case .refund: "arrow.uturn.backward"
        case .cardRepayment: "creditcard"
        case .ownTransfer: "arrow.left.arrow.right"
        case .income: "arrow.down.left"
        case .unresolved: "person"
        case .purchase, .fee: "circle.dashed"
        }
    }
    private var spokenDetail: String {
        guard !isFailed else { return "Failed, not counted" }
        return switch payment.kind {
        case .refund: "Refund"
        case .cardRepayment: "Card bill"
        case .ownTransfer: "Own transfer"
        case .income: "Money in"
        case .unresolved: "Spending or transfer?"
        case .purchase, .fee: ""
        }
    }
    private var isFailed: Bool { payment.status == .failed }
    private var name: String {
        payment.merchantText.isEmpty
            ? EntryDraft.placeholderName(kind: payment.kind, paymentMethod: payment.paymentMethod)
            : payment.merchantText
    }
}
