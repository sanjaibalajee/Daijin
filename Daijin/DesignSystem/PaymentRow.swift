import DaijinCore
import SwiftUI

/// A payment read from a source that isn't in the ledger yet. The same line as
/// `EntryRowView`, so it looks the way it will once it is.
struct PaymentRow: View {
    var payment: ObservationCandidate
    var hasCaption = false

    var body: some View {
        PaymentLine(
            symbol: symbol,
            tint: .stone,
            name: name,
            day: payment.eventAt,
            amount: isArriving ? payment.amount : payment.amount.magnitude,
            showsPlusSign: isArriving,
            isCounted: !isFailed && payment.kind.isCategorizable,
            isFailed: isFailed,
            spokenDetail: spokenDetail,
            hasCaption: hasCaption
        )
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
        case .ownTransfer: "Between my accounts"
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
