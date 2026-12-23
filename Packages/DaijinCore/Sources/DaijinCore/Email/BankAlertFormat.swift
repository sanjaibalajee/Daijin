import Foundation

/// One known layout of a bank's alerts. Written for Daijin from the general
/// shape of such alerts, and unproven until a redacted real sample passes.
struct BankAlertFormat: Sendable {
    enum Meaning: Sendable { case spent, refunded, declined }

    /// `issuer.instrument.name`, the stable part of the parser version.
    var id: String
    var issuer: Account.Issuer
    var instrument: AccountHint.Instrument
    var meaning: Meaning
    /// All must match. Together they supply the named groups of `Fields`.
    var patterns: [Pattern]
    /// Used when present.
    var optional: [Pattern] = []

    struct Fields {
        var amount: String
        var number: String?
        var merchant: String?
        var date: String?
        var time: String?
        var upiReference: String?
        /// `P2M` pays a shop, `P2A` pays a person's account.
        var upiKind: String?
        var isUPI: Bool

        /// What tells one payment from another in the same email.
        var identity: [String?] { [amount, merchant?.lowercased(), date, time, upiReference] }
    }

    /// Every distinct payment this format sees in the text.
    func read(_ text: AlertText) -> [Fields] {
        guard let lead = patterns.first else { return [] }
        let leads = lead.matches(in: text.flat)
        guard !leads.isEmpty else { return [] }
        var others: [[Pattern.Match]] = []
        for pattern in patterns.dropFirst() {
            let found = Self.matches(of: pattern, in: text.flat, or: text.lined)
            guard !found.isEmpty else { return [] }
            others.append(found)
        }
        others += optional.map { Self.matches(of: $0, in: text.lined, or: text.flat) }.filter { !$0.isEmpty }

        return leads.indices.compactMap { index in
            // Several payments in one email list their details in the same order.
            let parts = [leads[index]] + others.map { index < $0.count ? $0[index] : $0[0] }
            func value(_ name: String) -> String? {
                parts.lazy.compactMap { $0[name] }.first { !$0.isEmpty }
            }
            guard let amount = value("amount") else { return nil }
            let info = value("info")
            return Fields(
                amount: amount, number: value("number"), merchant: value("payee") ?? value("merchant") ?? info,
                date: value("date"), time: value("time"), upiReference: value("upi"), upiKind: value("p2")?.uppercased(),
                isUPI: value("upi") != nil || value("rail") != nil
            )
        }
    }
}

extension BankAlertFormat {
    private static func matches(of pattern: Pattern, in text: String, or fallback: String) -> [Pattern.Match] {
        let found = pattern.matches(in: text)
        return found.isEmpty ? pattern.matches(in: fallback) : found
    }
}

/// A segment's text in the two shapes patterns need.
struct AlertText {
    var lined: String
    var flat: String

    init(_ text: String) {
        lined = MailText.tidy(text)
        flat = MailText.flattened(lined)
    }
}

extension BankAlertFormat {
    // Shared pieces. An amount always carries its currency.
    static let money = "(?:INR|Rs\\.?|₹|USD|US\\$|EUR|GBP|AED|SGD|AUD|CAD|CHF|THB)\\s*\\d[\\d,]*(?:\\.\\d+)?"
    private static let amount = "(?<amount>\(money))"
    private static let number = "(?<number>[x*•\\d](?:[x*•\\d -]{0,24}\\d))"
    private static let numberLabel = "(?:no\\.?|number)?\\s*:?\\s*(?:ending\\s+(?:with|in)\\s+)?"
    private static let merchant = "(?<merchant>\\S.{0,79}?)"
    private static let date = "(?<date>\\d{1,2}[-/ ](?:\\d{1,2}|[a-z]{3,9})[-/ ,]{1,2}\\d{2,4})"
    private static let time = "(?:,?\\s*(?:at\\s+)?(?<time>\\d{1,2}:\\d{2}(?::\\d{2})?(?:\\s*[ap]m\\b)?))?"
    private static let done = "(?:has been |have been |was |is )?"

    static let all: [BankAlertFormat] = axis + hsbc

    private static let axis: [BankAlertFormat] = {
        let card = "(?:axis bank )?(?:credit )?card \(numberLabel)\(number)"
        return [
            // A table of labelled values, in any order.
            .init(id: "axis.card.summary", issuer: .axis, instrument: .card, meaning: .spent, patterns: [
                Pattern("transaction amount\\s*:?\\s*\(amount)"),
                Pattern("merchant(?: name)?\\s*:?\\s*\(merchant)(?=\\s+(?:axis bank|credit card|card no|date\\b|available|total)|$)"),
                Pattern("credit card \(numberLabel)\(number)(?=\\s+[a-z]|$)"),
                Pattern("date\\s*(?:&|and)\\s*time\\s*:?\\s*\(date)\(time)"),
            ]),
            .init(id: "axis.card.usage", issuer: .axis, instrument: .card, meaning: .spent, patterns: [
                Pattern("for using your \(card) for \(amount) at \(merchant) on \(date)\(time)"),
            ]),
            .init(id: "axis.card.spent", issuer: .axis, instrument: .card, meaning: .spent, patterns: [
                Pattern("\(amount) \(done)spent (?:on|using) (?:your )?\(card) at \(merchant) on \(date)\(time)"),
            ]),
            .init(
                id: "axis.account.debit", issuer: .axis, instrument: .account, meaning: .spent,
                patterns: [
                    Pattern("\(amount) \(done)debited from (?:your )?(?:axis bank )?(?:a/c|account) \(numberLabel)\(number) (?:on|at) \(date)\(time)"),
                ],
                optional: [
                    // UPI/P2M/reference/name, on a line of its own.
                    Pattern("\\bUPI/(?<p2>P2[AM])/(?<upi>\\d{12})/(?<payee>[^/\\n]{1,60})", [.caseInsensitive]),
                    Pattern("^transaction info\\s*:?\\s*(?<info>[^\\n]{1,60})$", [.caseInsensitive, .anchorsMatchLines]),
                ]
            ),
        ] + cardOutcomes(.axis, id: "axis", card: card, date: date, time: time)
    }()

    private static let hsbc: [BankAlertFormat] = {
        let card = "(?:hsbc )?(?:[a-z]+ ){0,2}credit card \(numberLabel)\(number)"
        return [
            .init(id: "hsbc.card.usage", issuer: .hsbc, instrument: .card, meaning: .spent, patterns: [
                Pattern("your \(card)\\s*,?\\s*has been used for \(amount) (?:for (?:a )?(?:payment to|purchase (?:at|from))|at) \(merchant) on \(date)\(time)"),
            ]),
            .init(
                id: "hsbc.account.debit", issuer: .hsbc, instrument: .account, meaning: .spent,
                patterns: [
                    Pattern("\(amount) \(done)debited from (?:your )?(?:hsbc )?(?:a/c|account) \(numberLabel)\(number) for (?<rail>UPI )?(?:payment|transaction|transfer) to \(merchant) on \(date)\(time)"),
                ],
                optional: [Pattern("UPI ref(?:erence)?\\.?\\s*(?:no\\.?|number)?\\s*:?\\s*(?<upi>\\d{12})\\b")]
            ),
        ] + cardOutcomes(.hsbc, id: "hsbc", card: card, date: date, time: time)
    }()

    /// Refunds and declines read alike at both banks.
    private static func cardOutcomes(
        _ issuer: Account.Issuer, id: String, card: String, date: String, time: String
    ) -> [BankAlertFormat] {
        [
            .init(id: "\(id).card.refund", issuer: issuer, instrument: .card, meaning: .refunded, patterns: [
                Pattern("\(amount) \(done)(?:credited|refunded) to (?:your )?\(card) (?:towards|as|for) (?:an? )?(?:refund|reversal)(?: (?:from|by|of) \(merchant))?(?: on \(date)\(time)|[.]|$)"),
            ]),
            .init(id: "\(id).card.decline", issuer: issuer, instrument: .card, meaning: .declined, patterns: [
                Pattern("transaction (?:of|for) \(amount)(?: at \(merchant))? (?:on|using|with) (?:your )?\(card)(?:(?! declined| failed| unsuccessful).){0,60}? \(done)(?:declined|failed|unsuccessful)"),
            ], optional: [Pattern(" on \(date)\(time)")]),
        ]
    }

    // MARK: - Names

    /// "Axis card alerts", for the parser version stored with an observation.
    static func title(forParserVersion version: String) -> String? {
        guard let format = all.first(where: { version.hasPrefix($0.id + "/") }) else { return nil }
        let bank = format.issuer.shortName
        let what = switch format.meaning {
        case .spent: "alerts"
        case .refunded: "refunds"
        case .declined: "declines"
        }
        return "\(bank) \(format.instrument.rawValue) \(what)"
    }
}

extension Account.Issuer {
    public var shortName: String {
        switch self {
        case .axis: "Axis"
        case .hsbc: "HSBC"
        case .other: "Bank"
        }
    }
}

extension AccountHint {
    /// "Axis card ·· 4321"
    public var title: String {
        let name = "\(issuer.shortName) \(instrument.rawValue)"
        return digits.isEmpty ? name : "\(name) ·· \(digits)"
    }
}

extension ReviewItem.AlertGroup {
    public var title: String {
        if parserVersion == WalletTap.version { return "Apple Pay taps" }
        return StatementLayout(version: parserVersion)?.title ?? BankAlertFormat.title(forParserVersion: parserVersion) ?? "Bank alerts"
    }
}
