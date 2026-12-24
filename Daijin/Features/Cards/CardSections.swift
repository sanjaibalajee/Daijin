import DaijinCore
import SwiftUI

/// The bill to pay next. It is about today, so past periods don't show it.
struct NextBillRow: View {
    var standing: CardStanding
    var bill: BillStatus
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink(value: LedgerRoute.card(standing.id)) {
            FigureRow(
                name: "\(standing.account.name) bill", figure: bill.figure(now: model.now),
                icon: bill.isUrgent(now: model.now, reminder: model.dueReminder.reminder) ? "exclamationmark.circle" : "calendar"
            )
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-bill")
    }
}

/// The cards side by side, each with what it says about itself below.
struct CardsRow: View {
    var cards: [CardStanding]
    var report: SpendingReport

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.medium) {
                ForEach(cards) { card in
                    NavigationLink(value: LedgerRoute.card(card.id)) {
                        CardTile(standing: card, look: cards.look(of: card.id), spent: spent(on: card))
                    }
                    .buttonStyle(PressableStyle())
                    // The next card shows at the edge, so nobody has to guess it's there.
                    .containerRelativeFrame(.horizontal) { width, _ in cards.count == 1 ? min(width, 420) : min(width * 0.84, 340) }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.large, for: .scrollContent)
        .padding(.horizontal, -Space.large)
        .accessibilityIdentifier("cards")
    }

    private func spent(on card: CardStanding) -> SpendingTotal? { report.accounts.first { $0.account.id == card.id }?.total }
}

private struct CardTile: View {
    var standing: CardStanding
    var look: PaymentCard.Look
    /// In the period on screen. `nil` when nothing was.
    var spent: SpendingTotal?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            PaymentCard(account: standing.account, look: look).padding(.bottom, Space.half)
            if let spent { CompactRow(name: "Spent", figure: spent.figure) }
            if let used = standing.used, let limit = standing.limit {
                CompactRow(name: standing.usedName, figure: "\(used.formatted()) of \(limit.amount.formatted())")
                ThinBar(used, of: limit.amount).padding(.bottom, Space.half)
            } else if let limit = standing.limit {
                CompactRow(name: standing.sharing.isEmpty ? "Limit" : "Limit for \(standing.sharing.count + 1) cards", figure: limit.amount.formatted())
            }
            if let bill = standing.bill {
                CompactRow(name: bill.isPaid ? "Bill of \(bill.bill.dueAt.bankDay)" : bill.due(now: model.now), figure: amount(of: bill))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("card")
    }

    private func amount(of bill: BillStatus) -> String {
        if bill.isPaid { return "Paid" }
        return bill.isPartlyPaid ? "\(bill.remaining.formatted()) left" : bill.remaining.formatted()
    }
}

/// `FigureRow` for the narrow column under a card.
private struct CompactRow: View {
    var name: String
    var figure: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                label
                Spacer(minLength: Space.medium)
                value.multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 0) { label; value }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: some View { Text(name).foregroundStyle(Color.secondaryInk) }
    private var value: some View {
        // Wraps in large text; an amount is never cut.
        Text(figure).monospacedDigit().contentTransition(.numericText()).fixedSize(horizontal: false, vertical: true)
    }
}

extension CardStanding {
    /// The bank's figure always comes with the day it is from. One limit can be for
    /// several cards, and so is what is used of it.
    var usedName: String {
        let used = sharing.isEmpty ? "Used" : "Used by \(sharing.count + 1) cards"
        return seenAt.map { "\(used), \($0.bankDay)" } ?? used
    }
}
