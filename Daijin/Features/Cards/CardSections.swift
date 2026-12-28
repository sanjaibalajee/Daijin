import DaijinCore
import SwiftUI

/// The bill to pay next. It is about today, so past periods don't show it. Once
/// its day has passed Daijin can't tell whether it was paid elsewhere, so the
/// user can say so, or put it away.
struct NextBillRow: View {
    var standing: CardStanding
    var bill: BillStatus
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            if bill.daysLeft(now: model.now) < 0 { answers }
        }
    }

    private var answers: some View {
        HStack(spacing: Space.small) {
            Button("Paid") { Task { await model.markPaid(bill) } }
                .buttonStyle(.quietCapsule(.leaf))
                .accessibilityLabel("\(standing.account.name) bill, paid")
                .accessibilityIdentifier("bill-paid")
            Button("Put away") { Task { await model.putAway(bill) } }
                .buttonStyle(.quietCapsule)
                .accessibilityLabel("\(standing.account.name) bill, put away")
                .accessibilityIdentifier("bill-put-away")
        }
        .padding(.leading, Row.iconWidth + Space.medium)
        .padding(.bottom, Space.medium)
    }

    private var row: some View {
        NavigationLink(value: LedgerRoute.card(standing.id)) {
            let isUrgent = bill.isUrgent(now: model.now, reminder: model.dueReminder.reminder)
            HStack(spacing: Space.medium) {
                IconSlot(isUrgent ? "exclamationmark" : "calendar", tint: isUrgent ? .persimmon : .leaf)
                FigureRow(name: "\(standing.account.name) bill", figure: bill.figure(now: model.now))
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-bill")
    }
}

extension AppModel {
    /// Records the rest of the bill as paid. The bank account's own email pairs
    /// with it, and the card's is a question in Review.
    @discardableResult
    func markPaid(_ status: BillStatus) async -> Bool {
        guard let account = status.bill.accountID else { return false }
        let now = now
        return await perform("Marked as paid") { store in
            try await store.add(EntryDraft(
                kind: .cardRepayment, amount: status.remaining, accountID: account, paymentMethod: .bankTransfer,
                occurredAt: status.paymentDate(now: now)
            ), now: now).undo
        }
    }

    /// Takes an overdue bill off Money. Its card still says that it is unpaid.
    func putAway(_ status: BillStatus) async {
        await perform("Bill put away") { store in try await store.putAwayBill(status.id) }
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
                        CardTile(standing: card, look: cards.look(of: card.account), spent: spent(on: card))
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
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.horizontal, -Space.page)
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
                ThinBar(used, of: limit.amount, tint: standing.limitTint).padding(.bottom, Space.half)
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
        .font(TextRole.sub.font)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: some View { Text(name).foregroundStyle(Color.secondaryInk) }
    private var value: some View {
        // Wraps in large text; an amount is never cut.
        Text(figure).monospacedDigit().rollsDigits(figure).fixedSize(horizontal: false, vertical: true)
    }
}

extension CardStanding {
    /// Green with room left, persimmon once four fifths are used. The figures beside it say the same.
    var limitTint: Tint {
        guard let used, let limit, limit.amount.minorUnits > 0 else { return .leaf }
        return used.minorUnits >= limit.amount.minorUnits / 5 * 4 ? .persimmon : .leaf
    }

    /// The bank's figure always comes with the day it is from. One limit can be for
    /// several cards, and so is what is used of it.
    var usedName: String {
        let used = sharing.isEmpty ? "Used" : "Used by \(sharing.count + 1) cards"
        return seenAt.map { "\(used), \($0.bankDay)" } ?? used
    }
}
