import Foundation

/// One known layout of a bank's emails or SMS. Written for Daijin from the general
/// shape of such alerts, and unproven until a redacted real sample passes.
struct BankAlertFormat: Sendable {
    enum Meaning: Sendable {
        case spent, refunded, declined, withdrawn
        /// Money that came into an account, from anyone and for any reason.
        case received
        /// The card's own word that a payment towards it arrived.
        case repaid
        /// Something was taken off what a card owes, and the bank doesn't say why.
        case credited

        /// Money arrives, so the amount is positive.
        var isIncoming: Bool { [.refunded, .received, .repaid, .credited].contains(self) }
    }

    /// `issuer.instrument.name`, the stable part of the parser version.
    var id: String
    var issuer: Account.Issuer
    var instrument: AccountHint.Instrument
    var meaning: Meaning
    /// All must match. Together they supply the named groups of `Fields`.
    var patterns: [Pattern]
    /// Used when present.
    var optional: [Pattern] = []
    /// Words that make the same layout mean something else.
    var excluding: Pattern?

    struct Fields {
        var amount: String
        var number: String?
        var merchant: String?
        var date: String?
        var time: String?
        var upiReference: String?
        /// `P2M` pays a shop, `P2A` pays a person's account.
        var upiKind: String?
        /// The bank's reference for a payment over any rail.
        var reference: String?
        var isUPI: Bool
        /// A debit card's purchase, written as money leaving the account.
        var isAtTill = false

        /// What tells one payment from another in the same alert.
        var identity: [String?] { [amount, merchant?.lowercased(), date, time, upiReference, reference] }
    }

    /// Every distinct payment this format sees in the text.
    func read(_ text: AlertText) -> [Fields] {
        guard let lead = patterns.first, excluding?.isFound(in: text.flat) != true else { return [] }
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
                amount: amount, number: value("number"), merchant: value("payee") ?? value("till") ?? value("merchant") ?? info,
                date: value("date"), time: value("time"), upiReference: value("upi"), upiKind: value("p2")?.uppercased(),
                reference: value("ref"), isUPI: value("upi") != nil || value("rail") != nil,
                isAtTill: value("till") != nil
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
    static let money = "(?:INR|Rs\\.?|₹|USD|US\\$|EUR|GBP|AED|SGD|AUD|CAD|CHF|THB|HKD|MOP|MYR|NZD|CNY|SAR|QAR)\\s*(?:\\d[\\d,]*(?:\\.\\d+)?|\\.\\d+)"
    private static let amount = "(?<amount>\(money))"
    private static let number = "(?<number>[x*•\\d](?:[x*•\\d -]{0,24}\\d))"
    private static let numberLabel = "(?:no\\.?|number)?\\s*:?\\s*(?:ending\\s+(?:(?:with|in)\\s+)?)?"
    private static let merchant = "(?<merchant>\\S.{0,79}?)"
    private static let date = "(?<date>\\d{1,2}[-/ ](?:\\d{1,2}|[a-z]{3,9})[-/ ,]{1,2}\\d{2,4})"
    private static let time = "(?:,?\\s*(?:at\\s+)?(?<time>\\d{1,2}:\\d{2}(?::\\d{2})?(?:\\s*[ap]m\\b)?))?"
    private static let done = "(?:has been |have been |was |is )?"

    static let all: [BankAlertFormat] = axis + hsbc

    private static let axis: [BankAlertFormat] = {
        let card = "(?:axis bank )?(?:credit )?card \(numberLabel)\(number)"
        let moment = Pattern("date\\s*(?:&|and)\\s*time\\s*:?\\s*\(date)\(time)")
        // A table of labelled values, in any order.
        let table = [
            Pattern("transaction amount\\s*(?:\\(INR\\))?\\s*:?\\s*\(amount)"),
            Pattern("merchant(?: name)?\\s*:?\\s*\(merchant)(?=\\s+(?:axis bank|credit card|card no|date\\b|available|total)|$)"),
            Pattern("credit card \(numberLabel)\(number)(?=\\s+[a-z]|$)"),
            moment,
        ]
        let reversal = "\\breversal of your transaction|transaction status\\s*:?\\s*reversed"
        let from = "(?:a/c|account) \(numberLabel)\(number)"
        // UPI/P2M/reference/name, with whatever follows the name.
        let upi = Pattern("\\bUPI/(?<p2>P2[AM])/(?<upi>\\d{12})/(?<payee>[^/\\n]{1,60}?)(?=\\s*(?:/|\\n|$|if this|feel free))", [.caseInsensitive])
        let credited = [
            Pattern("amount credited\\s*:?\\s*\(amount)"),
            Pattern("account number\\s*:?\\s*\(number)(?=\\s+[a-z]|$)"),
            moment,
        ]
        let info = Pattern("^transaction info\\s*:?\\s*(?<info>[^\\n]{1,60})$", [.caseInsensitive, .anchorsMatchLines])
        return [
            .init(
                id: "axis.card.summary", issuer: .axis, instrument: .card, meaning: .spent, patterns: table,
                excluding: Pattern("\(reversal)|\\bupcoming auto ?pay|\\bto be debited by")
            ),
            .init(id: "axis.card.reversal", issuer: .axis, instrument: .card, meaning: .refunded, patterns: table + [Pattern(reversal)]),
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
                    upi, info,
                    // A debit card: PUR/shop/terminal/code.
                    Pattern("\\bat (?:PUR)?/(?<till>[^/\\n]{1,60})/"),
                ]
            ),
            .init(
                id: "axis.account.summary", issuer: .axis, instrument: .account, meaning: .spent,
                patterns: [
                    Pattern("amount debited\\s*:?\\s*\(amount)"),
                    Pattern("account number\\s*:?\\s*\(number)(?=\\s+[a-z]|$)"),
                    moment,
                ],
                optional: [upi, info]
            ),
            .init(
                id: "axis.account.debited", issuer: .axis, instrument: .account, meaning: .spent,
                patterns: [Pattern("\(from) \(done)debited with \(amount) on \(date)\(time)")],
                optional: [
                    upi,
                    Pattern("\\bby (?:MOB/TPFT|(?:IMPS|NEFT|RTGS)(?:/P2[AM])?/[a-z0-9]{6,})/(?<payee>[^/.\\n]{1,60})"),
                    Pattern("\\d(?: IST)? by (?<info>[^.\\n]{1,60})"),
                ]
            ),
            // Only words that say why. Any other credit is money coming in.
            .init(id: "axis.account.refund", issuer: .axis, instrument: .account, meaning: .refunded, patterns: [
                Pattern("\(from) \(done)credited with \(amount) on \(date)\(time)(?: IST)? by (?:REFUND\\b(?:\\s*/\\s*(?<merchant>[^/.\\n]{1,60}))?|PUR REV\\b)"),
            ]),
            .init(id: "axis.account.refunded", issuer: .axis, instrument: .account, meaning: .refunded, patterns: credited + [
                Pattern("transaction info\\s*:?\\s*(?:REFUND\\b(?:\\s*/\\s*(?<merchant>[^/.\\n]{1,60}?)(?=\\s*(?:/|\\n|$|if this|feel free)))?|PUR REV\\b)"),
            ]),
            // A UPI payment that failed after the money had left.
            .init(id: "axis.account.reversal", issuer: .axis, instrument: .account, meaning: .refunded, patterns: [
                Pattern("\(from) \(done)credited with \(amount) on \(date)\(time)(?: IST)? by UPI/CRADJ\\b(?:/(?<upi>\\d{12})\\b)?"),
            ]),
            .init(id: "axis.account.reversed", issuer: .axis, instrument: .account, meaning: .refunded, patterns: credited + [
                Pattern("transaction info\\s*:?\\s*UPI/CRADJ\\b(?:/(?<upi>\\d{12})\\b)?"),
            ]),
            // From a shop, which may be giving something back or paying the user.
            .init(id: "axis.account.shop", issuer: .axis, instrument: .account, meaning: .credited, patterns: [
                Pattern("\(from) \(done)credited with \(amount) on \(date)\(time)(?: IST)? by (?=UPI/P2M/)"),
            ], optional: [upi]),
            .init(
                id: "axis.account.shops", issuer: .axis, instrument: .account, meaning: .credited,
                patterns: credited + [Pattern("transaction info\\s*:?\\s*(?=UPI/P2M/)")], optional: [upi]
            ),
            .init(
                id: "axis.account.credit", issuer: .axis, instrument: .account, meaning: .received,
                patterns: credited, optional: [upi, info],
                // A shop's money coming back. The user should hear about that.
                excluding: Pattern("transaction info\\s*:?\\s*(?:UPI/P2M/|UPI/CRADJ/|REFUND\\b|PUR REV\\b)")
            ),
            .init(
                id: "axis.account.credited", issuer: .axis, instrument: .account, meaning: .received,
                patterns: [
                    Pattern("\(from) \(done)credited with \(amount) on \(date)\(time)(?: IST)? by (?!REFUND\\b|PUR REV\\b|UPI/CRADJ/|UPI/P2M/)"),
                ],
                optional: [
                    upi,
                    Pattern("\\bby (?:IMPS|NEFT|RTGS)(?:/P2[AM])?/[a-z0-9]{6,}/(?<payee>[^/.\\n]{1,60})"),
                    Pattern("\\d(?: IST)? by (?<info>[^.\\n]{1,60})"),
                ]
            ),
        ] + cardOutcomes(.axis, id: "axis", card: card, date: date, time: time)
    }()

    private static let hsbc: [BankAlertFormat] = {
        let card = "(?:hsbc )?(?:[a-z]+ ){0,2}credit card \(numberLabel)\(number)"
        return [
            .init(id: "hsbc.card.usage", issuer: .hsbc, instrument: .card, meaning: .spent, patterns: [
                Pattern("your \(card)\\s*,?\\s*(?:has been|was) used for (?:a (?:transaction|purchase|payment) (?:of|for) )?\(amount) (?:for (?:a )?(?:payment to|purchase (?:at|from))|at) \(merchant) on \(date)\(time)"),
            ]),
            .init(
                id: "hsbc.account.debit", issuer: .hsbc, instrument: .account, meaning: .spent,
                patterns: [
                    Pattern("\(amount) \(done)debited from (?:your )?(?:hsbc )?(?:a/c|account) \(numberLabel)\(number) for (?<rail>UPI )?(?:payment|transaction|transfer) to \(merchant) on \(date)\(time)"),
                ],
                optional: [Pattern("UPI ref(?:erence)?\\.?\\s*(?:no\\.?|number)?\\s*:?\\s*(?<upi>\\d{12})\\b")]
            ),
            .init(id: "hsbc.card.payment", issuer: .hsbc, instrument: .card, meaning: .repaid, patterns: [
                Pattern("your payment of \(amount) for your \(card) \(done)(?:successfully )?posted to your card account on \(date)"),
            ]),
            // A payment, a refund or cashback. It says "credits" for all of them.
            .init(id: "hsbc.card.credit", issuer: .hsbc, instrument: .card, meaning: .credited, patterns: [
                Pattern("received credits of \(amount) on your \(card) on \(date)"),
            ]),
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
                Pattern("transaction (?:attempt )?(?:of|for) \(amount)(?: at \(merchant))? (?:on|using|with) (?:your )?\(card)(?:(?! declined| failed| unsuccessful).){0,60}? \(done)(?:declined|failed|unsuccessful)"),
            ], optional: [Pattern(" on \(date)\(time)")]),
        ]
    }

    // MARK: - Names

    /// "Axis card alerts", for the parser version stored with an observation.
    static func title(forParserVersion version: String) -> String? {
        guard let format = (all + messages).first(where: { version.hasPrefix($0.id + "/") }) else { return nil }
        let what = switch format.meaning {
        case .spent: format.isMessage ? "SMS" : "alerts"
        case .refunded: "refunds"
        case .declined: "declines"
        case .withdrawn: "withdrawals"
        case .received: "money in"
        case .repaid: "payments"
        case .credited: "credits"
        }
        return "\(format.issuer.shortName) \(format.instrument.title) \(what)"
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

extension AccountHint.Instrument {
    public var title: String {
        switch self {
        case .card: "card"
        case .debitCard: "debit card"
        case .account: "account"
        }
    }
}

extension AccountHint {
    /// "Axis card ·· 4321"
    public var title: String {
        let name = "\(issuer.shortName) \(instrument.title)"
        return digits.isEmpty ? name : "\(name) ·· \(digits)"
    }
}

extension ReviewItem.AlertGroup {
    public var title: String {
        if parserVersion == WalletTap.version { return "Apple Pay taps" }
        if WalletNoticeReader.reads(parserVersion) { return "Wallet notifications" }
        if parserVersion == BankEmailReader.provenGroup { return "Bank emails" }
        let title = StatementLayout(version: parserVersion)?.title ?? BankAlertFormat.title(forParserVersion: parserVersion) ?? "Bank alerts"
        // A bank's app is read with the formats of its SMS.
        return isFromNotifications && title.hasSuffix(" SMS") ? title.dropLast(3) + "notifications" : title
    }

    /// Whether notifications brought all of these, and no SMS did.
    public var isFromNotifications: Bool {
        rows.allSatisfy { $0.sources.contains(.notification) && !$0.sources.contains(.sms) }
    }
}
