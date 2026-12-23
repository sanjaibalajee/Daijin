import DaijinCore
import SwiftUI

/// One ledger entry in a list.
struct EntryRowView: View {
    var row: EntryRow
    var showsDate = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        layout {
            CategoryIcon(row: row)
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Text(row.entry.merchantName).lineLimit(2)
                if showsDate {
                    Text(row.entry.occurredAt.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.half) {
                if row.statusText != nil {
                    Image(systemName: row.statusSymbol)
                        .imageScale(.small)
                        .foregroundStyle(Color.secondaryInk)
                        .accessibilityHidden(true)
                }
                AmountText(money: displayAmount, showsPlusSign: row.entry.kind == .refund || row.entry.kind == .income)
                    .foregroundStyle(row.isCounted ? Color.primary : Color.secondaryInk)
                    .strikethrough(row.entry.lifecycle == .failed)
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        // The icons say these to everyone else.
        .accessibilityValue(spokenDetail)
    }

    /// Outgoing amounts read as plain prices; arriving money carries a plus.
    private var displayAmount: Money {
        row.entry.kind == .refund || row.entry.kind == .income ? row.entry.amount : row.entry.amount.magnitude
    }

    private var spokenDetail: String {
        let place = switch row.entry.kind {
        case .unresolved: "Spending or transfer?"
        case .ownTransfer: "Own transfer"
        case .cardRepayment: "Card bill"
        case .income: "Money in"
        case .purchase, .fee, .refund: row.category?.name ?? "No category yet"
        }
        return [place, row.statusText].compactMap(\.self).joined(separator: ", ")
    }
}

extension EntryRow {
    /// A statement alone gives the day, not the time.
    var when: String { sources == [.statement] ? entry.occurredAt.bankDay : entry.occurredAt.stamp }

    /// Whether the amount is part of confirmed spending.
    var isCounted: Bool {
        entry.kind.isCategorizable && (entry.lifecycle == .confirmed || entry.lifecycle == .posted)
    }

    /// Only shown when the amount is not simply confirmed spending.
    var statusText: String? {
        switch entry.lifecycle {
        case .failed: "Failed, not counted"
        case .scheduled: "Upcoming"
        case .provisional: "Awaiting"
        case .confirmed, .posted:
            switch entry.kind {
            case .refund: "Refund"
            case .cardRepayment, .ownTransfer: "Not spending"
            case .unresolved: "Needs a look"
            case .purchase, .fee, .income: nil
            }
        }
    }

    var statusSymbol: String {
        switch entry.lifecycle {
        case .failed: "xmark"
        case .scheduled: "calendar"
        case .provisional: "clock"
        case .confirmed, .posted:
            switch entry.kind {
            case .refund: "arrow.uturn.backward"
            case .unresolved: "questionmark"
            default: "arrow.left.arrow.right"
            }
        }
    }
}
