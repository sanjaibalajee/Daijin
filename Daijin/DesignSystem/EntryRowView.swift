import DaijinCore
import SwiftUI

/// A payment on one line: icon, name, day, amount. Entries in the ledger and
/// payments only read from a source so far both use it, so one looks the way the
/// other will. It owns the row's height.
struct PaymentLine: View {
    /// `nil` where something else leads the row, such as a checkmark.
    var symbol: String?
    /// The color of its category, on the icon alone.
    var tint: Tint?
    var name: String
    var day: Date?
    /// The time instead of the day, on a page about one day.
    var showsTime = false
    /// Beside the amount, when it is not simply confirmed spending.
    var statusSymbol: String?
    var amount: Money
    var showsPlusSign = false
    /// Whether the amount is part of confirmed spending.
    var isCounted = true
    var isFailed = false
    /// The icons say this to everyone else.
    var spokenDetail = ""
    /// Shares one row with a caption, which then decides the height.
    var hasCaption = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        // In large text the amount goes under the name, never under the icon.
        let words = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        // The day goes under the name in large text, so neither is cut.
        let title = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        HStack(alignment: isLarge ? .top : .center, spacing: Space.medium) {
            if let symbol {
                if let tint { IconSlot(symbol, tint: tint) } else { IconSlot(symbol) }
            }
            words {
                title {
                    Text(name).lineLimit(2)
                    if let day {
                        Text(showsTime ? day.formatted(date: .omitted, time: .shortened) : day.formatted(.dateTime.day().month(.abbreviated))).type(.sub).fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.half) {
                    if let statusSymbol {
                        Image(systemName: statusSymbol)
                            .imageScale(.small)
                            .foregroundStyle(Color.secondaryInk)
                            .accessibilityHidden(true)
                    }
                    AmountText(money: amount, showsPlusSign: showsPlusSign)
                        .foregroundStyle(isCounted ? Color.primary : Color.secondaryInk)
                        .strikethrough(isFailed)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(minHeight: hasCaption ? nil : Row.height)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenDetail)
    }
}

/// One ledger entry in a list.
struct EntryRowView: View {
    var row: EntryRow
    var showsDate = false
    var showsTime = false
    /// Off where a checkmark takes its place.
    var showsIcon = true
    var hasCaption = false

    var body: some View {
        let icon = CategoryIcon(row: row)
        PaymentLine(
            symbol: showsIcon ? icon.symbol : nil,
            tint: icon.tint,
            name: row.entry.merchantName,
            // A statement alone knows no time.
            day: showsDate || showsTime && row.sources != [.statement] ? row.entry.occurredAt : nil,
            showsTime: showsTime,
            statusSymbol: row.statusText == nil ? nil : row.statusSymbol,
            amount: displayAmount,
            showsPlusSign: isArriving,
            isCounted: row.isCounted,
            isFailed: row.entry.lifecycle == .failed,
            spokenDetail: spokenDetail,
            hasCaption: hasCaption
        )
    }

    /// Outgoing amounts read as plain prices; arriving money carries a plus.
    private var displayAmount: Money { isArriving ? row.entry.amount : row.entry.amount.magnitude }

    private var isArriving: Bool {
        row.entry.kind == .refund || row.entry.kind == .income || (row.entry.kind == .ownTransfer && !row.entry.amount.isNegative)
    }

    private var spokenDetail: String {
        let place = switch row.entry.kind {
        case .unresolved: "Spending or transfer?"
        case .ownTransfer: "Between my accounts"
        case .cardRepayment: "Card bill"
        case .income: "Money in"
        case .purchase, .fee, .refund: row.category?.name ?? "No category yet"
        }
        // Unless the status already says so.
        let kind = row.entry.kind == .refund && row.statusText != "Refund" ? "Refund" : nil
        return [kind, place, row.statusText].compactMap(\.self).joined(separator: ", ")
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
        case .provisional: "Not counted yet"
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
