import Foundation

/// SMS layouts. Written for Daijin from the general shape of such messages, and
/// unproven until a redacted real sample passes.
extension BankAlertFormat {
    static let messages: [BankAlertFormat] = messages(.axis, bank: "(?:axis bank )?") + messages(.hsbc, bank: "(?:hsbc )?")

    var isMessage: Bool { id.contains(".sms.") }

    private static let amount = "(?<amount>\(money))"
    /// One unbroken run, so the date that follows can't become part of it.
    private static let number = "(?:no\\.?|number)?\\s*:?\\s*(?:ending\\s+(?:with\\s+|in\\s+)?)?(?<number>[x*•\\d][x*•\\d-]{0,24}\\d)"
    private static let month = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}"
    /// The year may be missing, and the time may be printed with dots.
    private static let moment = "(?<date>\\d{1,2}[-/]\\d{1,2}[-/]\\d{2,4}|\\d{1,2}[- ]?\(month)[- ,]{0,2}\\d{2,4}(?![:.]?\\d)|\\d{1,2}[- ]?\(month)\\b)"
        + "(?:,?\\s*(?:at\\s+)?(?<time>\\d{1,2}:\\d{2}(?::\\d{2})?(?:\\s*[ap]m\\b)?|\\d{1,2}\\.\\d{2}\\.\\d{2}))?(?:\\s*(?:IST|hrs)\\b)?"
    private static let done = "(?:has been |have been |was |is )?"
    private static let account = "(?:a/c|ac|acct|account)"
    /// Where a shop's name stops: the end, or the bank's next words.
    private static let end = "(?=\\s*[.;,(-]?\\s*(?:$|\\n|\\(|\(BankAlertFormat.funds)|not you|if not|ref\\b|reference|upi ref|call\\s+(?:us\\b|\\+?\\d)|sms\\b|to block|never\\b|do not|don[’']t|convert\\b|axis bank\\s*$|hsbc\\s*$))"
    private static let shop = "(?<merchant>\\S.{0,79}?)"
    private static let reference = Pattern("\\bref(?:erence)?\\.?\\s*(?:no\\.?|number)?\\s*:?\\s*(?<ref>\\d{12})\\b")
    /// A word of its own, so the "BLOCKUPI" in a footer says nothing.
    private static let rail = Pattern("(?<rail>\\bUPI\\b)")
    private static let slashes = Pattern(
        "\\bUPI/(?<p2>P2[AM])/(?<upi>\\d{12})/(?<payee>[^/\\n]{1,60}?)\(end)", [.caseInsensitive, .anchorsMatchLines]
    )
    private static let payee = Pattern("\\b(?:to|towards)\\s+(?:vpa\\s+)?(?!\\+?\\d{6,}(?:[\\s.,]|$))(?<payee>\\S[^\\n]{0,79}?)(?: on \\d[^.]{0,30})?\(end)")
    /// "for Credit Card bill payment"
    private static let bill = Pattern("\\bfor\\s+(?<info>[^.\\n]{0,20}credit card[^.\\n]{0,30}?)(?: on \\d[^.]{0,30})?\(end)")

    /// What is left in the account, not what was paid.
    static let funds = "(?:(?:avl|avail(?:able)?|current|closing|ledger)\\.? (?:bal(?:ance)?|limit|lmt|credit)\\b|(?:bal(?:ance)?|limit|lmt)\\.?\\s*(?:is|:|-)?\\s*\(money))"

    private static func messages(_ issuer: Account.Issuer, bank: String) -> [BankAlertFormat] {
        let name = issuer.rawValue
        let credit = "(?:your )?\(bank)(?:credit )?card \(number)"
        let debit = "(?:your )?\(bank)debit card \(number)"
        let from = "(?:your )?\(bank)\(account) \(number)"

        func card(_ id: String, _ instrument: AccountHint.Instrument, _ card: String) -> [BankAlertFormat] {
            [
                .init(id: "\(name).sms.\(id).lines", issuer: issuer, instrument: instrument, meaning: .spent, patterns: [
                    Pattern("spent \(amount) \(card) \(moment) \(shop)\(end)"),
                ]),
                .init(id: "\(name).sms.\(id).spent", issuer: issuer, instrument: instrument, meaning: .spent, patterns: [
                    Pattern("\(amount) \(done)spent (?:on|using|with|from) \(card) (?:at|for) \(shop)(?: on \(moment))?\(end)"),
                ]),
                .init(id: "\(name).sms.\(id).used", issuer: issuer, instrument: instrument, meaning: .spent, patterns: [
                    Pattern("\(card),? \(done)(?:used|charged) (?:for |with )?\(amount) (?:at|for) \(shop)(?: on \(moment))?\(end)"),
                ]),
                .init(id: "\(name).sms.\(id).refund", issuer: issuer, instrument: instrument, meaning: .refunded, patterns: [
                    Pattern("\(amount) (?:refund )?\(done)(?:credited|refunded|reversed) to \(card)(?: (?:as|for|towards) (?:an? )?(?:refund|reversal))?(?: (?:from|by|of) \(shop))?(?: on \(moment))?\(end)"),
                ]),
                .init(id: "\(name).sms.\(id).decline", issuer: issuer, instrument: instrument, meaning: .declined, patterns: [
                    Pattern("(?:transaction|txn|payment) (?:of|for) \(amount)(?: at \(shop))? (?:on|using|with) \(card) \(done)(?:declined|failed|unsuccessful)"),
                ], optional: [Pattern(" on \(moment)")]),
            ]
        }

        return card("card", .card, credit) + card("debit", .debitCard, debit) + [
            .init(
                id: "\(name).sms.account.debit", issuer: issuer, instrument: .account, meaning: .spent,
                patterns: [Pattern("\(amount) \(done)debited (?:from )?\(from),? (?:on )?\(moment)")],
                optional: [slashes, payee, bill, reference, rail]
            ),
            // The shop first, then the date.
            .init(
                id: "\(name).sms.account.shop", issuer: issuer, instrument: .account, meaning: .spent,
                patterns: [Pattern("\(amount) \(done)debited (?:from )?\(from) (?:on|at) (?=[a-z])\(shop) \(moment)")],
                optional: [reference, rail]
            ),
            .init(
                id: "\(name).sms.account.debited", issuer: issuer, instrument: .account, meaning: .spent,
                patterns: [Pattern("\(from) \(done)debited (?:with |by |for )?\(amount)(?: on \(moment))?")],
                optional: [slashes, payee, bill, reference, rail]
            ),
            .init(
                id: "\(name).sms.account.refund", issuer: issuer, instrument: .account, meaning: .refunded,
                patterns: [Pattern("\(amount) \(done)(?:credited|refunded|reversed) to \(from)(?: on \(moment))?")],
                optional: [slashes, reference, rail]
            ),
            .init(id: "\(name).sms.atm", issuer: issuer, instrument: .account, meaning: .withdrawn, patterns: [
                Pattern("\(amount) \(done)withdrawn (?:from|using) \(from)(?: on \(moment))?(?: (?:at|from) \(shop))?\(end)"),
            ]),
        ]
    }
}
