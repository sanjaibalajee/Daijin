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
            Image(systemName: isRefund ? "arrow.uturn.backward" : isFailed ? "xmark" : "circle.dashed")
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
            AmountText(money: isRefund ? payment.amount : payment.amount.magnitude, showsPlusSign: isRefund)
                .foregroundStyle(isFailed ? Color.secondaryInk : Color.primary)
                .strikethrough(isFailed)
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isRefund ? "Refund" : isFailed ? "Failed, not counted" : "")
    }

    private var isRefund: Bool { payment.kind == .refund }
    private var isFailed: Bool { payment.status == .failed }
    private var name: String {
        payment.merchantText.isEmpty
            ? EntryDraft.placeholderName(kind: payment.kind, paymentMethod: payment.paymentMethod)
            : payment.merchantText
    }
}
