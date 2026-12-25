import Foundation

/// Reads one bank SMS into a candidate payment, or says why it isn't one.
///
/// What a message is about is settled from its words before any amount is read:
/// a code, a failure or a reminder can never become a payment, whatever number
/// it mentions.
public struct BankMessageReader: Sendable {
    public static let version = "sms-1"

    /// Formats that read a redacted real sample correctly. Only these may enter
    /// the ledger without a check. `BankMessageTests` fails if one has no sample.
    public static let provenFormats: Set<String> = []

    static let formatIDs = Set(BankAlertFormat.messages.map(\.id))

    private let proven: Set<String>

    public init(provenFormats: Set<String> = Self.provenFormats) {
        proven = provenFormats
    }

    /// - Parameter id: Becomes the item's identity, so saving it twice adds it once.
    public func read(_ message: BankMessage, id: String = UUID().uuidString) -> AlertReading {
        let text = AlertText(message.text)
        let header = message.sender.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : BankName.header($0) } ?? .unknown
        if header == .person || text.flat.isEmpty { return .ignored(.unrelated) }

        // First, so a code is dropped whoever sent it.
        if Self.isCode(text.flat) { return .ignored(.oneTimePassword) }
        if header == .promotion { return .ignored(.notAPayment) }
        let issuers = if case .bank(let issuer) = header { [issuer] } else { BankName.issuers(in: text.flat) }
        guard !issuers.isEmpty else { return .ignored(.unrelated) }

        let topic = Self.topic(of: text)
        let meanings: Set<BankAlertFormat.Meaning>
        /// What it is if no format fits.
        var reminder: IgnoredReason?
        switch topic {
        case .ignored(let reason):
            // Unless it says that money already left. The rest may be a footer.
            guard Self.paid.isFound(in: text.flat) else { return .ignored(reason) }
            meanings = [.spent, .withdrawn]
            reminder = reason == .upcoming ? .unreadable : reason
        case .failed: meanings = [.declined]
        case .moneyBack: meanings = [.refunded]
        case .open: meanings = [.spent, .withdrawn]
        }

        let found = BankAlertFormat.messages
            .filter { issuers.contains($0.issuer) && meanings.contains($0.meaning) }
            .flatMap { format in format.read(text).map { (format: format, fields: $0) } }
        guard let chosen = found.first else {
            return .ignored(topic == .failed ? .decline : topic == .moneyBack ? .unreadable : reminder ?? Self.reason(for: text.flat))
        }
        // Two banks, two amounts, or two shops or times in one format. An amount
        // inside a shop's name belongs to another payment.
        let perFormat = Dictionary(grouping: found, by: \.format.id).values.map { Set($0.map(\.fields.identity)).count }
        guard Set(found.map(\.format.issuer)).count == 1, Set(found.map(\.fields.amount)).count == 1,
              perFormat.allSatisfy({ $0 == 1 }), !found.contains(where: { Self.anyMoney.isFound(in: $0.fields.merchant ?? "") }),
              let amount = BankEmailReader.amount(chosen.fields.amount)
        else { return .ignored(topic == .failed ? .decline : .unreadable) }

        let isTrusted = proven.contains(chosen.format.id) && header == .bank(chosen.format.issuer)
            && !Self.offer.isFound(in: text.flat) && amount.currencyCode == "INR"
        let isReversal = topic == .moneyBack && Self.failure.isFound(in: text.flat)
        return .payment(Self.candidate(
            chosen.format, chosen.fields, amount, isReversal: isReversal, isTrusted: isTrusted, id: id, message: message
        ))
    }

    private static func candidate(
        _ format: BankAlertFormat, _ fields: BankAlertFormat.Fields, _ amount: Money,
        isReversal: Bool, isTrusted: Bool, id: String, message: BankMessage
    ) -> ObservationCandidate {
        let event = BankEmailReader.eventTime(fields, receivedAt: message.receivedAt)
        let isIncoming = format.meaning.isIncoming
        let isCard = format.instrument != .account
        let payee = fields.merchant ?? ""
        let paysCard = !isCard && !isIncoming && creditCard.isFound(in: payee)

        let kind: LedgerEntry.Kind = switch format.meaning {
        // A payment that failed was never spending. It takes something off only
        // if the debit is here too, which the ledger knows.
        case .refunded: isReversal ? .income : .refund
        case .received: .income
        case .repaid: .cardRepayment
        case .credited: .refund
        case .withdrawn: .ownTransfer
        // Money sent from an account to a name may be going to a friend.
        case .spent, .declined: paysCard ? .cardRepayment : isCard || fields.upiKind == "P2M" && !mayPayCard.isFound(in: payee) ? .purchase : .unresolved
        }
        let reference = fields.upiReference ?? fields.reference
        return ObservationCandidate(
            source: .sms,
            transport: .shortcut,
            sourceScope: LedgerStore.messageScope,
            sourceItemID: id,
            referenceKind: reference == nil ? nil : fields.isUPI ? .upi : .bankReference,
            referenceValue: reference,
            accountID: nil,
            accountHint: AccountHint(
                issuer: format.issuer, instrument: format.instrument, digits: BankEmailReader.lastDigits(of: fields.number ?? "")
            ),
            kind: kind,
            paymentMethod: isCard || format.meaning == .withdrawn ? .card : fields.isUPI ? .upi : .bankTransfer,
            amount: isIncoming ? amount : Money(minorUnits: -amount.minorUnits, currencyCode: amount.currencyCode),
            merchantText: MerchantText.clean(payee),
            status: format.meaning == .declined ? .failed : .confirmed,
            eventAt: event.date,
            isEventTimeExact: event.isExact,
            receivedAt: message.receivedAt,
            parserVersion: "\(format.id)/1",
            needsCheck: !isTrusted || event.isDoubtful,
            cardFigures: format.instrument == .card ? CardBillFormat.figures(in: AlertText(message.text)) : nil
        )
    }

    // MARK: - What it is about

    enum Topic: Equatable {
        case ignored(IgnoredReason)
        case failed
        case moneyBack
        /// Possibly a payment.
        case open
    }

    static func topic(of text: AlertText) -> Topic {
        let flat = text.flat
        // Money already returned. A promise to return it is still a failure.
        if moneyBack.isFound(in: flat), !promise.isFound(in: flat) { return .moneyBack }
        if BankEmailReader.saysItFailed(text) || failure.isFound(in: withoutConditions(text)) { return .failed }
        if BankEmailReader.statement.isFound(in: flat) || dues.isFound(in: flat) { return .ignored(.statement) }
        if repayment.isFound(in: flat) { return .ignored(.cardRepayment) }
        if upcoming.isFound(in: flat) { return .ignored(.upcoming) }
        return .open
    }

    /// Why no format fits a message that might have been a payment.
    private static func reason(for flat: String) -> IgnoredReason {
        let isOffer = offer.isFound(in: flat), hasNumber = BankEmailReader.maskedNumber.isFound(in: flat)
        // An offer in the footer doesn't undo what was paid.
        if paid.isFound(in: flat), hasNumber || !isOffer { return .unreadable }
        if (isOffer ? usedCard : used).isFound(in: flat), hasNumber, anyMoney.isFound(in: balance.replacing(in: flat, with: " ")) { return .unreadable }
        if BankEmailReader.moneyIn.isFound(in: flat) { return .moneyIn }
        if isOffer { return .notAPayment }
        // An amount beside one of the user's own numbers is no advert, unless it
        // is only what's left.
        return moved.isFound(in: flat) || hasNumber && anyMoney.isFound(in: balance.replacing(in: flat, with: " ")) ? .unreadable : .notAPayment
    }

    static func isCode(_ flat: String) -> Bool {
        if BankEmailReader.oneTimePassword.isFound(in: flat) { return true }
        // "Never share your OTP" is a footer, not a code.
        let rest = warning.replacing(in: flat, with: " ")
        return BankEmailReader.oneTimePasswordSubject.isFound(in: rest) && (!moved.isFound(in: rest) || codeBeforeName.isFound(in: rest))
    }

    private static func withoutConditions(_ text: AlertText) -> String {
        text.flat.split(whereSeparator: { ".!?".contains($0) }).filter { !conditional.isFound(in: String($0)) }.joined(separator: ". ")
    }

    private static let warning = Pattern("(?:never|do not|don[’']?t|not)\\s+(?:\\w+\\s+){0,2}?(?:shares?|disclose|reveal|asks?|give)\\b[^.]*")
    private static let codeBeforeName = Pattern("\\b\\d{4,8}\\b\\s+(?:is|as)\\b")
    private static let conditional = Pattern("\\b(?:if|in case|when|should)\\b|\\bnot you\\b|\(BankEmailReader.mayBe)")
    private static let failure = Pattern("\\b(?:declined|unsuccessful|failed|rejected|could not be (?:processed|completed)|not (?:been )?(?:processed|completed|approved))\\b")
    private static let moneyBack = Pattern("\\b(?:credited|refunded|reversed)\\b(?=.*\\b(?:refund|reversal|reversed|refunded)\\b)|\\b(?:refund|reversal)\\b.{0,60}\\bcredited\\b")
    static let promise = Pattern("\\b(?:will|shall|would|to) be (?:auto[- ]?)?(?:credited|refunded|reversed|returned)|\\bwithin \\d+")
    private static let dues = Pattern("\\b(?:total|min(?:imum)?)\\.? (?:amt|amount)?\\.? ?due\\b")
    private static let repayment = Pattern(
        "\\bpayment of .{1,40}?(?:received|credited)\\b|\\breceived (?:your |a )?payment|\\bthank you for (?:your |the )?payment"
    )
    private static let upcoming = Pattern(
        "\\b(?:will|shall|would|to) be (?:auto[- ]?)?(?:debited|charged|deducted|processed|presented|paid)|\\b(?:is|are) (?:due|scheduled)\\b"
            + "|\\bupcoming\\b|\\bscheduled (?:for|on)\\b|\\bdue on\\b|\\breminder\\b|\\bhas requested\\b|\\brequest(?:ed)? (?:money|for)\\b"
            + "|\\bmandate\\b.{0,80}?\\b(?:created|registered|set ?up|approved|activated|revoked|cancelled|paused|modified)\\b"
    )
    private static let verbs = "(?:spent|debited|charged|withdrawn|paid|sent|transferred)"
    private static let moved = Pattern("\\b\(verbs)\\b.{0,30}?\(BankAlertFormat.money)|\(BankAlertFormat.money).{0,30}?\\b\(verbs)\\b")
    /// Says that money left, not that it will or could.
    static let paid = Pattern(
        "\(BankAlertFormat.money) (?:has been |have been |was |is )?\(verbs)\\b(?! by \\w+ to win)|(?<!\\bbe )\\b\(verbs) (?:with |by |for )?\(BankAlertFormat.money)"
            + "|(?<!\\bconvert )(?<!\\bconvert your )\\b(?:txn|transaction|purchase) (?:of|for) \(BankAlertFormat.money) (?:has been |was |is )?(?:done|made|completed|successful)\\b"
    )
    /// "Card XX4321 used at", but not "when it is used at".
    private static let used = Pattern("(?<!\\bis )(?<!\\bbe )(?<!\\bwhen )(?<!\\bif )\\bused (?:at|for|on)\\b|\\b(?:txn|transaction|purchase) (?:at|done|made)\\b")
    /// The same beside an offer, where "purchase at" may be the advert's.
    private static let usedCard = Pattern("[x*•\\d]\\d{2,3} (?:was |has been )?used (?:at|for|on)\\b")
    static let balance = Pattern("\\b\(BankAlertFormat.funds)(?:.{0,60}?\(BankAlertFormat.money))?")
    private static let offer = Pattern(
        "\\bemis?\\b|\\bpre-?approved\\b|\\bt&c|\\bapply now\\b|\\beligible\\b|\\bup ?to \\d+ ?%|\\boffer\\b|\\bget .{0,30}\\boff\\b"
    )
    /// CRED takes money for card bills, and also for shops and rent. Only the user
    /// knows which it was.
    static let mayPayCard = Pattern("^cred\\b")
    static let creditCard = Pattern("\\bcredit ?card\\b")
    private static let anyMoney = Pattern(BankAlertFormat.money)
}
