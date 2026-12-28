import Foundation

/// Reads what a bank writes about a card itself: the bill, and the figures printed
/// beside a payment. Both only ever become something the user is asked about.
enum CardBillFormat {
    struct Bill: Hashable {
        var digits: String
        var total: Money
        var minimum: Money?
        var dueAt: Date
        /// This email came with the statement, rather than as a reminder of it.
        var isStatement: Bool
        var id: String
    }

    /// `nil` when there is no bill in the text, or nothing to pay on it.
    static func read(_ text: AlertText, subject: String, issuer: Account.Issuer, receivedAt: Date) -> Bill? {
        let bill = switch issuer {
        case .axis: axis(text.flat, subject: subject)
        case .hsbc: hsbc(text.flat)
        case .other: Bill?.none
        }
        // A bill is due within weeks of the email about it. Another date was misread.
        guard let bill, bill.dueAt > receivedAt - 60 * 86_400, bill.dueAt < receivedAt + 60 * 86_400,
              (bill.minimum?.minorUnits ?? 0) <= bill.total.minorUnits else { return nil }
        return bill
    }

    // MARK: - Axis

    /// The three headings, then the three values below them. "Cr" means the bank
    /// owes the user.
    private static let axisTable = Pattern(
        "total amount due\\b.{0,60}?minimum amount due\\b.{0,20}?payment due date\\s*(?:\\([^)]*\\))?\\s*:?\\s*"
            + "(?<total>\(plain))\\s*(?:dr\\b)?\\s+(?<minimum>\(plain))\\s*(?:dr\\b)?\\s+(?<date>\\d{1,2}[/-]\\d{1,2}[/-]\\d{4})\\b"
    )
    private static let plain = "\\d[\\d,]*(?:\\.\\d{1,2})?"
    private static let axisSubject = Pattern("credit card statement ending\\s+(?:with\\s+)?(?<number>[x*•]*\\d{2,4})\\b")

    private static func axis(_ text: String, subject: String) -> Bill? {
        guard let match = axisTable.matches(in: text).first, let total = positive(match["total"]),
              let due = match["date"].flatMap({ BankDate.day(from: $0) }) else { return nil }
        let number = (axisSubject.matches(in: subject).first ?? axisSubject.matches(in: text).first)?["number"] ?? ""
        return Bill(
            digits: BankEmailReader.lastDigits(of: number), total: total, minimum: positive(match["minimum"]), dueAt: due,
            isStatement: true, id: "axis.card.bill"
        )
    }

    // MARK: - HSBC

    private static let hsbcDue = Pattern(
        "payment is due on your (?:hsbc )?(?:[a-z]+\\+? ){0,3}credit card ending (?:(?:with|in) )?(?<number>[x*•]*\\d{2,4}) by (?<date>\\d{1,2}[-/ ][a-z0-9]{1,9}[-/ ]\\d{4})\\b"
    )
    private static let hsbcTotal = Pattern("total amount due\\s*:?\\s*(?:INR|Rs\\.?|₹)\\s*(?<amount>\(plain))")
    private static let hsbcMinimum = Pattern("minimum amount due\\s*:?\\s*(?:INR|Rs\\.?|₹)\\s*(?<amount>\(plain))")

    private static func hsbc(_ text: String) -> Bill? {
        guard let match = hsbcDue.matches(in: text).first, let due = match["date"].flatMap({ BankDate.day(from: $0) }),
              let total = positive(hsbcTotal.matches(in: text).first?["amount"]) else { return nil }
        return Bill(
            digits: BankEmailReader.lastDigits(of: match["number"] ?? ""), total: total,
            minimum: positive(hsbcMinimum.matches(in: text).first?["amount"]), dueAt: due, isStatement: false, id: "hsbc.card.bill"
        )
    }

    private static func positive(_ text: String?) -> Money? {
        guard let money = text.flatMap(Money.parseINR), money.minorUnits > 0, money.minorUnits <= EntryDraft.largestAmount.minorUnits
        else { return nil }
        return money
    }

    // MARK: - Beside a payment

    private static let rupees = "\\s*(?:\\(INR\\))?\\s*:?\\s*(?:INR|Rs\\.?|₹)?\\s*(?<amount>-?\(plain))"
    private static let available = Pattern("\\b(?:available|avl\\.?|avbl\\.?) (?:credit )?(?:limit|lmt)\\*?\(rupees)")
    private static let limit = Pattern("\\btotal credit limit\\*?\(rupees)")
    private static let owed = Pattern("(?<!total )(?<!minimum )\\bamount due\(rupees)")

    static func figures(in text: AlertText) -> CardFigures? {
        // Two different values for one name say nothing.
        func value(_ pattern: Pattern) -> Int64? {
            let found = Set(pattern.matches(in: text.flat).compactMap { $0["amount"] }.compactMap { Money.parseINR($0)?.minorUnits })
            guard found.count == 1, let only = found.first, abs(only) <= EntryDraft.largestAmount.minorUnits else { return nil }
            return only
        }
        let figures = CardFigures(availableMinor: value(available), limitMinor: value(limit).flatMap { $0 > 0 ? $0 : nil }, owedMinor: value(owed))
        return figures == CardFigures() ? nil : figures
    }
}
