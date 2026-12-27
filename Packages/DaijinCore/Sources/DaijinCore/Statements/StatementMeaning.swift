import Foundation

/// What a statement line was, judged by the bank's own words. Anything the words
/// don't settle is left open for the user.
struct StatementMeaning {
    var kind: LedgerEntry.Kind
    var group: StatementTotals.Group
    var method: LedgerEntry.PaymentMethod
    var name: String
    var reference: (kind: PaymentObservation.ReferenceKind, value: String)?
    /// The words allow another reading.
    var isUncertain = false

    init(details: String, reference: String?, isDebit: Bool, isCard: Bool) {
        let words = details.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        self = isCard ? Self.card(details, words, isDebit: isDebit) : Self.account(details, words, isDebit: isDebit)
        if self.reference == nil, let reference { self.reference = Self.reference(reference) }
        name = MerchantText.clean(name)
    }

    private init(
        _ kind: LedgerEntry.Kind, _ group: StatementTotals.Group, _ method: LedgerEntry.PaymentMethod,
        _ name: String, isUncertain: Bool = false
    ) {
        self.kind = kind
        self.group = group
        self.method = method
        self.name = name
        self.isUncertain = isUncertain
    }

    // MARK: - Cards

    private static func card(_ details: String, _ words: [String], isDebit: Bool) -> StatementMeaning {
        let set = Set(words)
        guard isDebit else {
            if !set.isDisjoint(with: ["refund", "reversal", "reversed", "cashback", "waiver", "waived"]) {
                return .init(.refund, .credits, .card, details)
            }
            if !set.isDisjoint(with: ["payment", "autopay", "autodebit", "bbps"]) {
                return .init(.cardRepayment, .payments, .bankTransfer, details)
            }
            // Money sent to the card, though the bank doesn't call it a payment.
            if !set.isDisjoint(with: ["neft", "imps", "rtgs", "upi", "netbanking", "billdesk", "billpay", "bill", "cheque", "transfer"]) {
                return .init(.cardRepayment, .payments, .bankTransfer, details, isUncertain: true)
            }
            // A credit under a shop's name. Most likely a refund, but not said.
            return .init(.refund, .credits, .card, details, isUncertain: true)
        }
        if words.starts(with: ["cash", "advance"]) || words.starts(with: ["cash", "withdrawal"]) || set.contains("atm") {
            if set.isDisjoint(with: fees) { return .init(.ownTransfer, .cash, .card, details) }
        }
        if let charge = charge(words) {
            return .init(.fee, charge.isInterest ? .interest : .fees, .card, details, isUncertain: charge.isUncertain)
        }
        return .init(.purchase, .purchases, .card, details)
    }

    /// What a bank charges for cash is worded like the cash, with one of these.
    private static let fees: Set<String> = ["fee", "fees", "charge", "charges"]

    // MARK: - Bank accounts

    private static func account(_ details: String, _ words: [String], isDebit: Bool) -> StatementMeaning {
        let group: StatementTotals.Group = isDebit ? .purchases : .credits
        let set = Set(words)
        let isReversal = !set.isDisjoint(with: ["refund", "reversal", "reversed", "rev"])

        if words.first == "upi" {
            let upi = UPINarration(details)
            var meaning: StatementMeaning
            switch (isDebit, upi.isToMerchant) {
            case (true, true): meaning = .init(.purchase, group, .upi, upi.name)
            // A person may be the user, a friend or a small shop.
            case (true, false): meaning = .init(.unresolved, group, .upi, upi.name)
            case (false, true): meaning = .init(.refund, group, .upi, upi.name, isUncertain: !isReversal)
            case (false, false): meaning = isReversal ? .init(.refund, group, .upi, upi.name) : .init(.income, group, .upi, upi.name)
            }
            // Here only the full words will do. "Card" and "payment" may be a metro
            // card and the payer's own remark.
            if isDebit, namesCreditCard(details, set) {
                meaning.kind = .cardRepayment
            } else if meaning.kind == .purchase, BankMessageReader.mayPayCard.isFound(in: upi.name) {
                meaning.kind = .unresolved
            }
            meaning.reference = upi.reference.map { (.upi, $0) }
            return meaning
        }
        guard isDebit else {
            return isReversal ? .init(.refund, group, .bankTransfer, details) : .init(.income, group, .bankTransfer, details)
        }
        if let first = words.first, set.isDisjoint(with: fees),
           ["atm", "atw", "nwd", "eaw"].contains(first) || words.starts(with: ["cash", "wdl"]) || words.starts(with: ["cash", "withdrawal"]) {
            return .init(.ownTransfer, group, .card, details)
        }
        if let first = words.first, ["pos", "ecom", "pur", "purchase"].contains(first) {
            let shop = details.split(separator: "/", omittingEmptySubsequences: true).dropFirst()
                .first { $0.contains(where: \.isLetter) }
            return .init(.purchase, group, .card, shop.map(String.init) ?? details)
        }
        // After the shop: "POS/DEBIT CARD PAYMENT/SHOP" paid the shop.
        if paysCard(details, set) { return .init(.cardRepayment, group, .bankTransfer, details) }
        if let charge = charge(words) { return .init(.fee, group, .bankTransfer, details, isUncertain: charge.isUncertain) }
        return .init(.unresolved, group, .bankTransfer, details)
    }

    /// The bank itself says this paid a credit card.
    private static func paysCard(_ details: String, _ words: Set<String>) -> Bool {
        let text = details.lowercased()
        if text.contains("debit card") { return false }
        if namesCreditCard(details, words) { return true }
        return words.contains("card") && words.isDisjoint(with: otherCards) && !words.isDisjoint(with: ["payment", "bill", "billpay", "autopay", "dues"])
    }

    private static func namesCreditCard(_ details: String, _ words: Set<String>) -> Bool {
        let text = details.lowercased()
        return !text.contains("debit card") && (text.contains("credit card") || text.contains("creditcard"))
    }

    private static let otherCards: Set<String> = [
        "gift", "sim", "smart", "metro", "greeting", "greetings", "prepaid", "forex", "travel", "fuel", "id", "visiting", "business", "game", "library",
    ]

    // MARK: - Pieces

    private static let chargeHeads: Set<String> = ["fee", "fees", "charge", "charges", "gst", "igst", "cgst", "sgst", "interest", "surcharge", "markup"]
    private static let chargeWords: Set<String> = chargeHeads.union([
        "late", "payment", "annual", "membership", "joining", "renewal", "on", "finance", "overlimit", "over", "limit", "foreign",
        "currency", "transaction", "dcc", "fuel", "cash", "advance", "withdrawal", "processing", "emi", "service", "tax", "card",
        "credit", "debit", "retail", "for", "the", "of", "and", "sms", "alert", "alerts", "atm", "maintenance", "account", "minimum", "balance", "non",
    ])

    /// Only words banks use for their own charges. "BESCOM CHARGES" names someone
    /// else, so it stays a purchase to look at.
    private static func charge(_ words: [String]) -> (isInterest: Bool, isUncertain: Bool)? {
        let named = words.filter { $0.contains(where: \.isLetter) }
        guard named.contains(where: chargeHeads.contains) else { return nil }
        guard named.allSatisfy(chargeWords.contains) else { return nil }
        let isTax = !Set(named).isDisjoint(with: ["gst", "igst", "cgst", "sgst"])
        return (named.contains("interest") && !isTax || named.starts(with: ["finance", "charge"]) || named.starts(with: ["finance", "charges"]), false)
    }

    private static func reference(_ text: String) -> (kind: PaymentObservation.ReferenceKind, value: String)? {
        let value = text.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.uppercased()
        guard value.count >= 6, value.contains(where: { $0 != "0" }) else { return nil }
        return (value.count == 23 && value.allSatisfy(\.isNumber) ? .acquirerReference : .bankReference, value)
    }
}

/// "UPI/P2M/600000000003/SHOP/…" taken apart.
private struct UPINarration {
    var isToMerchant = false
    var reference: String?
    var name = ""

    init(_ details: String) {
        let parts = details.split(whereSeparator: { "/-".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.dropFirst()
        for part in parts {
            if ["P2M", "P2A", "P2P"].contains(part.uppercased()) {
                isToMerchant = part.uppercased() == "P2M"
            } else if reference == nil, part.count == 12, part.allSatisfy({ $0.isASCII && $0.isNumber }) {
                reference = part
            } else if name.isEmpty, part.contains(where: \.isLetter), !["DR", "CR", "UPI"].contains(part.uppercased()) {
                name = part
            }
        }
        if name.isEmpty { name = "UPI" }
    }
}
