import Foundation

/// Reads one bank email into a candidate payment, or says why it isn't one.
///
/// Nothing here guesses. An alert that looks like a payment but fits no format
/// is reported as unreadable, and a reading that isn't proven is marked for the
/// user to check.
public struct BankEmailReader: Sendable {
    /// Changes whenever a format does, so unreadable alerts are tried again.
    public static let version = "email-3"

    /// Formats that read a redacted real sample correctly. Only these may enter
    /// the ledger without a check. `BankEmailTests` fails if one has no sample.
    public static let provenFormats: Set<String> = [
        "axis.account.credit", "axis.account.credited", "axis.account.debit", "axis.account.debited", "axis.account.refund",
        "axis.account.reversal", "axis.account.summary", "axis.card.decline", "axis.card.summary", "hsbc.card.payment", "hsbc.card.usage",
    ]

    /// What a clear reading in a proven format is stored under.
    static let provenVersions = Set(provenFormats.map { "\($0)/1" })
    /// Stands for all of them where they are one question.
    static let provenGroup = "bank-email"

    static let formatIDs = Set(BankAlertFormat.all.map(\.id))

    private let proven: Set<String>

    public init(provenFormats: Set<String> = Self.provenFormats) {
        proven = provenFormats
    }

    public func read(_ mail: BankEmail) -> EmailReading {
        let bodies = [mail.plainText, mail.html.map(MailText.plain(fromHTML:))].compactMap(\.self)
            .map(MailText.tidy).filter { !$0.allSatisfy(\.isWhitespace) }
        guard !bodies.isEmpty else {
            return .ignored(BankSender.issuer(ofFrom: mail.sender) ?? mail.namedIssuer == nil ? .unrelated : .unreadable)
        }
        // Some alerts carry a plain part that only says "view in browser", so
        // the HTML gets a turn when the plain text holds no answer.
        var reading = read(bodies[0], of: mail)
        for body in bodies.dropFirst() {
            guard [.ignored(.notAPayment), .ignored(.unreadable), .ignored(.unrelated)].contains(reading) else { break }
            let next = read(body, of: mail)
            if next != .ignored(.unrelated), next != .ignored(.notAPayment) { reading = next }
        }
        return reading
    }

    // MARK: - Segments

    private func read(_ body: String, of mail: BankEmail) -> EmailReading {
        let direct = BankSender.issuer(ofFrom: mail.sender) ?? mail.namedIssuer
        var readings: [EmailReading] = []
        for segment in ForwardedMail.segments(of: body) {
            // The outer sender can't vouch for a message forwarded inside.
            let isForwarded = segment.forwardedFrom != nil
            guard let issuer = isForwarded ? BankSender.issuer(ofFrom: segment.forwardedFrom ?? "") : direct else { continue }
            // Forwarding says nothing about when the bank reported the payment.
            let sent = segment.sent.flatMap { mail.receivedAt - 366 * 86_400...mail.receivedAt + 300 ~= $0.date ? $0 : nil }
            let text = AlertText(segment.text)
            guard !text.flat.isEmpty else { continue }
            readings.append(read(
                text,
                subject: segment.subject ?? mail.subject,
                issuer: issuer,
                isVerified: !isForwarded && BankSender.isVerified(issuer, by: mail.authentication),
                sent: sent,
                mail: mail
            ))
        }

        let payments = readings.filter { if case .payment = $0 { true } else { false } }
        if payments.count == 1 { return payments[0] }
        let bills = Set(readings.filter { if case .bill = $0 { true } else { false } })
        if payments.isEmpty, bills.count == 1, let bill = bills.first { return bill }
        // Several purchases in one mail can't share its one identifier.
        if payments.count > 1 || readings.contains(.ignored(.unreadable)) { return .ignored(.unreadable) }
        return readings.first ?? .ignored(.unrelated)
    }

    private func read(
        _ text: AlertText,
        subject: String,
        issuer: Account.Issuer,
        isVerified: Bool,
        sent: SentDate?,
        mail: BankEmail
    ) -> EmailReading {
        // First, so a code can never be filed as the purchase it approves.
        if Self.oneTimePassword.isFound(in: text.flat) || Self.oneTimePasswordSubject.isFound(in: subject) {
            return .ignored(.oneTimePassword)
        }

        let found = BankAlertFormat.all.filter { $0.issuer == issuer }.flatMap { format in
            format.read(text).map { (format: format, fields: $0) }
        }
        guard let first = found.first else {
            return Self.bill(text, subject: subject, issuer: issuer, receivedAt: sent?.date ?? mail.receivedAt, mail: mail)
                ?? .ignored(Self.reason(for: text))
        }

        let successes = found.filter { $0.format.meaning != .declined }
        // Two formats may fit one alert, and print its details differently. Two
        // amounts, or two shops or times in one format, mean two payments.
        let relevant = successes.isEmpty ? found : successes
        let perFormat = Dictionary(grouping: relevant, by: \.format.id).values.map { Set($0.map(\.fields.identity)).count }
        guard Set(relevant.map(\.fields.amount)).count == 1, perFormat.allSatisfy({ $0 == 1 }) else {
            return .ignored(.unreadable)
        }
        let chosen = successes.first ?? first
        let isContradicted = !successes.isEmpty && Self.saysItFailed(text)

        guard let amount = Self.amount(chosen.fields.amount) else { return .ignored(.unreadable) }
        let receivedAt = sent?.date ?? mail.receivedAt
        let event = Self.eventTime(chosen.fields, receivedAt: receivedAt)
        let isDoubtful = isContradicted || event.isDoubtful
        let isTrusted = proven.contains(chosen.format.id) && isVerified && !isDoubtful && amount.currencyCode == "INR"

        let meaning = chosen.format.meaning
        let isCard = chosen.format.instrument == .card || chosen.fields.isAtTill
        let isPayingAShop = isCard
            || chosen.fields.upiKind == "P2M" && !BankMessageReader.mayPayCard.isFound(in: chosen.fields.merchant ?? "")
        // Paying the card's bill moves money. What the card bought is the spending.
        let paysCard = !isCard && !meaning.isIncoming && BankMessageReader.creditCard.isFound(in: chosen.fields.merchant ?? "")
        let kind: LedgerEntry.Kind = switch meaning {
        // A payment that failed was never spending. It takes something off only
        // if the debit is here too, which the ledger knows.
        case .refunded: PaymentObservation.isReversal(chosen.format.id + "/") ? .income : .refund
        case .credited: .refund
        case .received: .income
        case .repaid: .cardRepayment
        // Money sent from an account to a name may be going to a friend.
        case .spent, .declined, .withdrawn: paysCard ? .cardRepayment : isPayingAShop ? .purchase : .unresolved
        }
        let reference = chosen.fields.upiReference
        return .payment(ObservationCandidate(
            source: .email,
            transport: mail.transport,
            sourceScope: mail.mailbox,
            sourceItemID: mail.messageID,
            referenceKind: reference == nil ? nil : .upi,
            referenceValue: reference,
            accountID: nil,
            accountHint: AccountHint(
                issuer: issuer, instrument: chosen.format.instrument, digits: Self.lastDigits(of: chosen.fields.number ?? "")
            ),
            kind: kind,
            paymentMethod: isCard && meaning != .repaid ? .card : chosen.fields.isUPI ? .upi : .bankTransfer,
            amount: meaning.isIncoming ? amount : Money(minorUnits: -amount.minorUnits, currencyCode: amount.currencyCode),
            merchantText: MerchantText.clean(chosen.fields.merchant ?? ""),
            status: meaning == .declined ? .failed : .confirmed,
            eventAt: event.date,
            isEventTimeExact: event.isExact,
            receivedAt: receivedAt,
            isSentToTheSecond: sent?.hasSeconds == true ? true : nil,
            parserVersion: "\(chosen.format.id)/1\(isDoubtful ? "?" : "")",
            // Only the user knows what an unexplained credit was.
            needsCheck: !isTrusted || meaning == .credited,
            cardFigures: chosen.format.instrument == .card ? CardBillFormat.figures(in: text) : nil
        ))
    }

    private static func bill(
        _ text: AlertText, subject: String, issuer: Account.Issuer, receivedAt: Date, mail: BankEmail
    ) -> EmailReading? {
        CardBillFormat.read(text, subject: subject, issuer: issuer, receivedAt: receivedAt).map { bill in
            .bill(BillNotice(
                source: .email, sourceScope: mail.mailbox, sourceItemID: mail.messageID,
                hint: AccountHint(issuer: issuer, instrument: .card, digits: bill.digits), total: bill.total, minimum: bill.minimum,
                dueAt: bill.dueAt, issuedAt: bill.isStatement ? BankDate.calendar.startOfDay(for: receivedAt) : nil,
                receivedAt: receivedAt, parserVersion: "\(bill.id)/1"
            ))
        }
    }

    // MARK: - Not a payment

    private static func reason(for text: AlertText) -> IgnoredReason {
        let flat = text.flat
        if saysItFailed(text) { return .decline }
        if statement.isFound(in: flat) { return .statement }
        if repayment.isFound(in: flat) { return .cardRepayment }
        if upcoming.isFound(in: flat) { return .upcoming }
        if looksLikePayment.isFound(in: flat) { return .unreadable }
        if moneyIn.isFound(in: flat) { return .moneyIn }
        // An amount beside one of the user's own numbers is no advert. Better to
        // admit it than to call it "not a payment".
        if maskedNumber.isFound(in: flat), anyMoney.isFound(in: flat) || foreignMoney.isFound(in: flat) { return .unreadable }
        return .notAPayment
    }

    /// A sentence that states a failure, not one that explains what happens "if".
    static func saysItFailed(_ text: AlertText) -> Bool {
        text.lined.split(separator: "\n").flatMap { line in
            sentenceEnd.replacing(in: String(line), with: "\n").split(separator: "\n").map(String.init)
        }.contains { failure.isFound(in: $0) && !conditional.isFound(in: $0) }
    }

    static let code = "(?:\\botp\\b|one[- ]?time[- ]?(?:pass(?:word|code)|pin|code)|verification code)"
    static let oneTimePassword = Pattern(
        "\(code)(?:[^.]|\\.\\d|(?<=\\b(?:no|rs))\\.){0,160}?(?:\\bis\\b|:|-)\\s*\\d{4,8}\\b(?!\\s*\\d)|\\b\\d{4,8}\\b\\s+is\\s+(?:your|the)\\s+(?:[a-z-]+ ){0,4}?\(code)"
    )
    static let oneTimePasswordSubject = Pattern(code)
    private static let failure = Pattern(
        "(?:transaction|payment|purchase)\\b.{0,160}?\\b(?:declined|unsuccessful|failed|not (?:been )?(?:approved|processed|completed)|(?:could not|couldn[’']t|cannot) (?:be (?:processed|completed)|go through))"
    )
    static let conditional = Pattern("\\b(?:if|in case|when|should)\\b|\(mayBe)")
    /// The verb, not the month in "15-May-26" or "May 15".
    static let mayBe = "(?<!\\d)(?<!\\d[-/ .])\\bmay\\b(?![-/ ,]{1,2}\\d)"
    private static let sentenceEnd = Pattern("(?<=[.!?])(?<!\\b[Nn]o\\.)\\s+(?=[A-Z])", [])
    static let statement = Pattern("statement (?:is|has been|for).{0,60}?(?:ready|generated|available)|(?:total|minimum) amount due")
    private static let repayment = Pattern(
        "(?:received|thank you for) (?:a |your )?payment|payment of .{1,30}? (?:has been |was )?(?:received|credited)"
            + "|payment of \(BankAlertFormat.money) for your .{0,40}?credit card.{0,40}? posted"
    )
    private static let upcoming = Pattern("\\b(?:will be|is scheduled to be|is due to be) (?:debited|charged|deducted)|\\bupcoming (?:payment|debit|mandate|auto ?pay)|\\bto be debited by")
    private static let looksLikePayment = Pattern(
        "\(BankAlertFormat.money) (?:has been |was |is )?(?:spent|debited|charged|withdrawn|paid)\\b(?! by \\w+ to win)"
            + "|(?:has been|was) (?:used|debited|charged) (?:for|with|by) \(BankAlertFormat.money)"
    )
    // A shop's money coming back is a refund, which the user should hear about.
    static let moneyIn = Pattern("\\bamount credited\\s*:?\\s*\(BankAlertFormat.money)(?!.*\\bUPI/P2M/)|\(BankAlertFormat.money) (?:has been |was |is )?(?:credited|deposited|received)|\\bcredited (?:with|by|for) \(BankAlertFormat.money)")

    static let maskedNumber = Pattern("(?:[x*•]{2,}[ -]?|\\bending\\s+(?:with|in)\\s+)\\d{2,4}\\b")
    private static let anyMoney = Pattern(BankAlertFormat.money)
    static let foreignMoney = Pattern("\\b[A-Z]{3}\\s?\\d[\\d,]*(?:\\.\\d+)?\\b", [])

    // MARK: - Fields

    private static let currencySymbols = ["₹": "INR", "RS": "INR", "RS.": "INR", "US$": "USD"]

    /// `nil` for anything not exact: bad grouping, a third decimal, zero, or a
    /// size no card payment has.
    static func amount(_ text: String) -> Money? {
        guard let start = text.firstIndex(where: \.isNumber) else { return nil }
        var symbol = text[..<start].trimmingCharacters(in: .whitespaces).uppercased()
        var digits = String(text[start...])
        // "USD .67". In "Rs.67" the point belongs to the symbol.
        if symbol.count == 4 || symbol.count == 5, symbol.hasSuffix("."), symbol.prefix(3).allSatisfy(\.isLetter) {
            symbol = symbol.dropLast().trimmingCharacters(in: .whitespaces)
            digits = "0." + digits
        }
        while digits.hasSuffix(",") { digits.removeLast() } // The sentence's comma.
        guard let money = Money.parseINR(digits), money.minorUnits > 0,
              money.minorUnits <= EntryDraft.largestAmount.minorUnits
        else { return nil }
        return Money(minorUnits: money.minorUnits, currencyCode: currencySymbols[symbol] ?? symbol)
    }

    /// Only the final unbroken run of digits, and never more than four of them.
    static func lastDigits(of number: String) -> String {
        let run = String(number.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        return run.count < 2 ? "" : String(run.suffix(4))
    }

    // MARK: - Time

    static func eventTime(
        _ fields: BankAlertFormat.Fields,
        receivedAt: Date
    ) -> (date: Date, isExact: Bool, isDoubtful: Bool) {
        guard let printed = fields.date else { return (receivedAt, false, false) }
        let year: TimeInterval = 366 * 86_400
        guard let day = BankDate.day(from: printed, before: receivedAt), day > receivedAt - year, day < receivedAt + 86_400 else {
            return (receivedAt, false, true)
        }
        if let time = fields.time {
            guard let moment = BankDate.moment(time, on: day), moment < receivedAt + 86_400 else { return (receivedAt, false, true) }
            return (moment, true, false)
        }
        // Without a time, arrival is the best guess on the same day.
        if BankDate.calendar.isDate(day, inSameDayAs: receivedAt) { return (receivedAt, false, false) }
        // Paid just before midnight, reported just after it.
        if let next = BankDate.calendar.date(byAdding: .day, value: 1, to: day), (0..<120).contains(receivedAt.timeIntervalSince(next)) {
            return (next - 1, true, false)
        }
        return (BankDate.noon(of: day), false, false)
    }
}
