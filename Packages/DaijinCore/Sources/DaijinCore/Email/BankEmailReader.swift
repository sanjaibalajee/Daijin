import Foundation

/// Reads one bank email into a candidate payment, or says why it isn't one.
///
/// Nothing here guesses. An alert that looks like a payment but fits no format
/// is reported as unreadable, and a reading that isn't proven is marked for the
/// user to check.
public struct BankEmailReader: Sendable {
    /// Changes whenever a format does, so unreadable alerts are tried again.
    public static let version = "email-1"

    /// Formats that read a redacted real sample correctly. Only these may enter
    /// the ledger without a check. `BankEmailTests` fails if one has no sample.
    public static let provenFormats: Set<String> = []

    static let formatIDs = Set(BankAlertFormat.all.map(\.id))

    private let proven: Set<String>

    public init(provenFormats: Set<String> = Self.provenFormats) {
        proven = provenFormats
    }

    public func read(_ mail: BankEmail) -> EmailReading {
        let bodies = [mail.plainText, mail.html.map(MailText.plain(fromHTML:))].compactMap(\.self)
            .map(MailText.tidy).filter { !$0.allSatisfy(\.isWhitespace) }
        guard !bodies.isEmpty else {
            return .ignored(BankSender.issuer(ofFrom: mail.sender) == nil ? .unrelated : .unreadable)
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
        let direct = BankSender.issuer(ofFrom: mail.sender)
        var readings: [EmailReading] = []
        for segment in ForwardedMail.segments(of: body) {
            // The outer sender can't vouch for a message forwarded inside.
            let isForwarded = segment.forwardedFrom != nil
            guard let issuer = isForwarded ? BankSender.issuer(ofFrom: segment.forwardedFrom ?? "") : direct else { continue }
            let text = AlertText(segment.text)
            guard !text.flat.isEmpty else { continue }
            readings.append(read(
                text,
                subject: segment.subject ?? mail.subject,
                issuer: issuer,
                isVerified: !isForwarded && BankSender.isVerified(issuer, by: mail.authentication),
                mail: mail
            ))
        }

        let payments = readings.filter { if case .payment = $0 { true } else { false } }
        if payments.count == 1 { return payments[0] }
        // Several purchases in one mail can't share its one identifier.
        if payments.count > 1 || readings.contains(.ignored(.unreadable)) { return .ignored(.unreadable) }
        return readings.first ?? .ignored(.unrelated)
    }

    private func read(
        _ text: AlertText,
        subject: String,
        issuer: Account.Issuer,
        isVerified: Bool,
        mail: BankEmail
    ) -> EmailReading {
        // First, so a code can never be filed as the purchase it approves.
        if Self.oneTimePassword.isFound(in: text.flat) || Self.oneTimePasswordSubject.isFound(in: subject) {
            return .ignored(.oneTimePassword)
        }

        let found = BankAlertFormat.all.filter { $0.issuer == issuer }.flatMap { format in
            format.read(text).map { (format: format, fields: $0) }
        }
        guard let first = found.first else { return .ignored(Self.reason(for: text)) }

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
        let event = Self.eventTime(chosen.fields, receivedAt: mail.receivedAt)
        let isTrusted = proven.contains(chosen.format.id) && isVerified && !isContradicted && !event.isDoubtful
            && amount.currencyCode == "INR"

        let isRefund = chosen.format.meaning == .refunded
        let isPayingAShop = chosen.format.instrument == .card || chosen.fields.upiKind == "P2M"
        let reference = chosen.fields.upiReference
        return .payment(ObservationCandidate(
            source: .email,
            transport: .gmail,
            sourceScope: mail.mailbox,
            sourceItemID: mail.messageID,
            referenceKind: reference == nil ? nil : .upi,
            referenceValue: reference,
            accountID: nil,
            accountHint: AccountHint(
                issuer: issuer, instrument: chosen.format.instrument, digits: Self.lastDigits(of: chosen.fields.number ?? "")
            ),
            // Money sent from an account to a name may be going to a friend.
            kind: isRefund ? .refund : isPayingAShop ? .purchase : .unresolved,
            paymentMethod: chosen.format.instrument == .card ? .card : chosen.fields.isUPI ? .upi : .bankTransfer,
            amount: isRefund ? amount : Money(minorUnits: -amount.minorUnits, currencyCode: amount.currencyCode),
            merchantText: Self.merchantName(chosen.fields.merchant ?? ""),
            status: chosen.format.meaning == .declined ? .failed : .confirmed,
            eventAt: event.date,
            isEventTimeExact: event.isExact,
            receivedAt: mail.receivedAt,
            parserVersion: "\(chosen.format.id)/1",
            needsCheck: !isTrusted
        ))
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
    private static func saysItFailed(_ text: AlertText) -> Bool {
        text.lined.split(separator: "\n").flatMap { line in
            sentenceEnd.replacing(in: String(line), with: "\n").split(separator: "\n").map(String.init)
        }.contains { failure.isFound(in: $0) && !conditional.isFound(in: $0) }
    }

    private static let code = "(?:\\botp\\b|one[- ]?time[- ]?(?:pass(?:word|code)|pin|code)|verification code)"
    private static let oneTimePassword = Pattern(
        "\(code)(?:[^.]|\\.\\d|(?<=\\b(?:no|rs))\\.){0,160}?(?:\\bis\\b|:|-)\\s*\\d{4,8}\\b(?!\\s*\\d)|\\b\\d{4,8}\\b\\s+is\\s+(?:your|the)\\s+(?:[a-z-]+ ){0,4}?\(code)"
    )
    private static let oneTimePasswordSubject = Pattern(code)
    private static let failure = Pattern(
        "(?:transaction|payment|purchase)\\b.{0,160}?\\b(?:declined|unsuccessful|failed|not (?:been )?(?:approved|processed|completed)|(?:could not|couldn[’']t|cannot) (?:be (?:processed|completed)|go through))"
    )
    private static let conditional = Pattern("\\b(?:if|in case|when|should|may)\\b")
    private static let sentenceEnd = Pattern("(?<=[.!?])\\s+(?=[A-Z])", [])
    private static let statement = Pattern("statement (?:is|has been|for).{0,60}?(?:ready|generated|available)|(?:total|minimum) amount due")
    private static let repayment = Pattern(
        "(?:received|thank you for) (?:a |your )?payment|payment of .{1,30}? (?:has been |was )?(?:received|credited)"
    )
    private static let upcoming = Pattern("\\b(?:will be|is scheduled to be|is due to be) (?:debited|charged|deducted)|\\bupcoming (?:payment|debit|mandate)")
    private static let looksLikePayment = Pattern(
        "\(BankAlertFormat.money) (?:has been |was |is )?(?:spent|debited|charged|withdrawn|paid)\\b(?! by \\w+ to win)"
            + "|(?:has been|was) (?:used|debited|charged) (?:for|with|by) \(BankAlertFormat.money)"
    )
    private static let moneyIn = Pattern("\(BankAlertFormat.money) (?:has been |was |is )?(?:credited|deposited|received)")

    private static let maskedNumber = Pattern("(?:[x*•]{2,}[ -]?|\\bending\\s+(?:with|in)\\s+)\\d{2,4}\\b")
    private static let anyMoney = Pattern(BankAlertFormat.money)
    private static let foreignMoney = Pattern("\\b[A-Z]{3}\\s?\\d[\\d,]*(?:\\.\\d+)?\\b", [])

    // MARK: - Fields

    private static let currencySymbols = ["₹": "INR", "RS": "INR", "RS.": "INR", "US$": "USD"]

    /// `nil` for anything not exact: bad grouping, a third decimal, zero, or a
    /// size no card payment has.
    private static func amount(_ text: String) -> Money? {
        guard let start = text.firstIndex(where: \.isNumber) else { return nil }
        let symbol = text[..<start].trimmingCharacters(in: .whitespaces).uppercased()
        var digits = String(text[start...])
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

    private static func merchantName(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:-*")))
        // A long number in a payee line could be an account.
        return String(longNumber.replacing(in: trimmed, with: "").trimmingCharacters(in: .whitespaces).prefix(80))
    }

    private static let longNumber = Pattern("\\d{8,}")

    // MARK: - Time

    /// Banks print Indian time without saying so.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    private static func eventTime(
        _ fields: BankAlertFormat.Fields,
        receivedAt: Date
    ) -> (date: Date, isExact: Bool, isDoubtful: Bool) {
        guard let printed = fields.date else { return (receivedAt, false, false) }
        let year: TimeInterval = 366 * 86_400
        guard let day = day(from: printed), day > receivedAt - year, day < receivedAt + 86_400 else {
            return (receivedAt, false, true)
        }
        if let time = fields.time {
            guard let moment = moment(time, on: day), moment < receivedAt + 86_400 else { return (receivedAt, false, true) }
            return (moment, true, false)
        }
        // Without a time, arrival is the best guess on the same day.
        if calendar.isDate(day, inSameDayAs: receivedAt) { return (receivedAt, false, false) }
        return (calendar.date(byAdding: .hour, value: 12, to: day) ?? day, false, false)
    }

    /// Day first, as Indian banks write it.
    private static func day(from text: String) -> Date? {
        let parts = text.split { "-/ ,".contains($0) }.map(String.init)
        guard parts.count == 3, let day = Int(parts[0]), var year = Int(parts[2]) else { return nil }
        let named = months.firstIndex { parts[1].lowercased().hasPrefix($0) }.map { $0 + 1 }
        guard let month = Int(parts[1]) ?? named else { return nil }
        if year < 100 { year += 2000 }
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else { return nil }
        // The calendar turns 45 December into January. That was a misreading.
        return calendar.dateComponents([.year, .month, .day], from: date) == components ? date : nil
    }

    private static func moment(_ text: String, on day: Date) -> Date? {
        let lowercased = text.lowercased()
        let numbers = lowercased.filter { $0.isNumber || $0 == ":" }.split(separator: ":").compactMap { Int($0) }
        guard numbers.count >= 2, var hour = numbers.first else { return nil }
        if lowercased.hasSuffix("pm"), hour < 12 { hour += 12 }
        if lowercased.hasSuffix("am"), hour == 12 { hour = 0 }
        let second = numbers.count > 2 ? numbers[2] : 0
        guard (0..<24).contains(hour), (0..<60).contains(numbers[1]), (0..<60).contains(second) else { return nil }
        return calendar.date(bySettingHour: hour, minute: numbers[1], second: second, of: day)
    }
}
