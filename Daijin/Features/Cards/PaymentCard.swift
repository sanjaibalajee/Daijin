import DaijinCore
import SwiftUI

/// A drawing of one of the user's cards, with a face of its own and light that moves
/// over it. It has the feeling of the bank and none of its marks.
struct PaymentCard: View {
    /// The four faces. White reads on each of them at 7 to 1 or better.
    enum Look: CaseIterable {
        case plum, clay, navy, forest

        var color: Color {
            switch self {
            case .plum: Color(red: 0.357, green: 0.165, blue: 0.306)
            case .clay: Color(red: 0.561, green: 0.227, blue: 0.110)
            case .navy: Color(red: 0.122, green: 0.165, blue: 0.267)
            case .forest: Color(red: 0.122, green: 0.302, blue: 0.227)
            }
        }

        /// Close to the color of the plastic, so the drawing is known at a glance.
        init(_ account: Account) {
            switch account.issuer {
            case .axis: self = .plum
            case .hsbc: self = .clay
            case .other, nil: self = .navy
            }
        }
    }

    var account: Account
    var look: Look

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .firstTextBaseline) {
                Text(bank).fontWeight(.semibold)
                Spacer(minLength: Space.small)
                if account.issuer != nil, !nickname.isEmpty { Text(nickname).opacity(0.85) }
            }
            Spacer(minLength: Space.small)
            if let lastFour = account.lastFour {
                HStack(spacing: Space.small) {
                    HStack(spacing: 3) {
                        ForEach(0..<4, id: \.self) { _ in Circle().frame(width: Space.half, height: Space.half) }
                    }
                    .opacity(0.85)
                    Text(lastFour).monospacedDigit()
                }
            }
        }
        // Like print on a real card: it stops growing with the card, never drops
        // below 13 pt, and VoiceOver reads all of it.
        .shrinksToFit(.body)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(.white)
        .padding(Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .aspectRatio(1.586, contentMode: .fit)
        .background { face }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous) }

    /// Lit from above, with two wide rings pressed into it. The light also gives a dark
    /// card its edge on a black page.
    private var face: some View {
        shape
            .fill(look.color)
            .overlay {
                GeometryReader { card in
                    ForEach([1.1, 0.72] as [CGFloat], id: \.self) { size in
                        Circle()
                            .strokeBorder(.white.opacity(0.07), lineWidth: card.size.height * 0.11)
                            .frame(width: card.size.height * size * 1.5, height: card.size.height * size * 1.5)
                            .position(x: card.size.width * 0.96, y: card.size.height * 1.02)
                    }
                }
                .clipShape(shape)
            }
            .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.10), .black.opacity(0.14)], startPoint: .top, endPoint: .bottom)) }
            .sheen(in: shape)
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

/// A card or an account by its color, in front of its name.
struct AccountDot: View {
    var account: Account
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 12

    var body: some View {
        Circle()
            .fill(account.kind == .creditCard ? model.cards.look(of: account).color : account.kind.tint.color)
            .overlay { Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1) }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

extension [CardStanding] {
    /// The face nearest to its bank that no card before it has taken, so two of them
    /// beside each other are never alike.
    func look(of account: Account) -> PaymentCard.Look {
        let looks = PaymentCard.Look.allCases
        var taken: [PaymentCard.Look] = []
        for card in map(\.account) {
            if taken.count == looks.count { taken = [] }
            let own = PaymentCard.Look(card), look = taken.contains(own) ? looks.first { !taken.contains($0) } ?? own : own
            if card.id == account.id { return look }
            taken.append(look)
        }
        return PaymentCard.Look(account)
    }

    /// Bills that still have to be paid, the one due first at the top. Not an
    /// overdue one that was put away or has a newer statement after it.
    func unpaidBills(now: Date) -> [CardStanding] {
        filter { $0.bill?.isOnMoney(now: now) == true }.sorted { ($0.bill?.bill.dueAt ?? .distantFuture) < ($1.bill?.bill.dueAt ?? .distantFuture) }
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
