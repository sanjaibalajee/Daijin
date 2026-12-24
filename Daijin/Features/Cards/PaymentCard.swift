import DaijinCore
import SwiftUI

/// A drawing of one of the user's cards. Never a bank's own colors or marks.
struct PaymentCard: View {
    /// Which of the three looks a card has. It goes by its place among the cards,
    /// so two of them beside each other are never alike.
    enum Look: CaseIterable { case solid, outline, gray }

    var account: Account
    var look: Look

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .firstTextBaseline) {
                Text(bank).fontWeight(.semibold)
                Spacer(minLength: Space.small)
                if account.issuer != nil, !nickname.isEmpty { Text(nickname).opacity(0.7) }
            }
            Spacer(minLength: Space.small)
            if let lastFour = account.lastFour {
                HStack(spacing: Space.small) {
                    HStack(spacing: 3) {
                        ForEach(0..<4, id: \.self) { _ in Circle().frame(width: Space.half, height: Space.half) }
                    }
                    .opacity(0.7)
                    Text(lastFour).monospacedDigit()
                }
            }
        }
        // Like print on a real card: it stops growing with the card, never drops
        // below 13 pt, and VoiceOver reads all of it.
        .shrinksToFit(.body)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(look == .solid ? Color.ground : Color.primary)
        .padding(Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .aspectRatio(1.586, contentMode: .fit)
        .background { shape.fill(fill) }
        .overlay { if look == .outline { shape.strokeBorder(Color.secondaryInk, lineWidth: 1) } }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous) }

    private var fill: Color {
        switch look {
        case .solid: .primary
        case .outline: .ground
        case .gray: .surfaceRaised
        }
    }

    private var bank: String {
        account.issuer.flatMap { $0 == .other ? nil : $0.shortName } ?? account.name
    }

    /// The card's own name without the bank's, which already stands beside it.
    private var nickname: String {
        guard bank != account.name else { return "" }
        return account.name.hasPrefix(bank + " ") ? String(account.name.dropFirst(bank.count + 1)) : account.name
    }

    private var spoken: String { account.lastFour.map { "\(account.name), ending \($0)" } ?? account.name }
}

extension [CardStanding] {
    func look(of id: Account.ID) -> PaymentCard.Look {
        let looks = PaymentCard.Look.allCases
        return looks[(firstIndex { $0.id == id } ?? 0) % looks.count]
    }

    /// Bills that still have to be paid, the one due first at the top.
    var unpaidBills: [CardStanding] {
        filter { $0.bill?.isPaid == false }.sorted { ($0.bill?.bill.dueAt ?? .distantFuture) < ($1.bill?.bill.dueAt ?? .distantFuture) }
    }
}

// MARK: - Words

extension BillStatus {
    /// "₹12,400, due 5 Jan"
    func figure(now: Date) -> String {
        if isPaid { return "\(bill.total.formatted()), paid" }
        return "\(remaining.formatted())\(isPartlyPaid ? " left" : ""), \(due(now: now).lowercasedFirst)"
    }

    /// "Due 5 Jan"
    func due(now: Date) -> String {
        switch daysLeft(now: now) {
        case 0: "Due today"
        case 1: "Due tomorrow"
        case ..<0: "Was due \(bill.dueAt.bankDay)"
        default: "Due \(bill.dueAt.bankDay)"
        }
    }

    /// From five days before, or whenever the user wants to be reminded, and until
    /// it is paid.
    func isUrgent(now: Date, reminder: DueReminder?) -> Bool { !isPaid && daysLeft(now: now) <= max(5, reminder?.daysBefore ?? 0) }
}
