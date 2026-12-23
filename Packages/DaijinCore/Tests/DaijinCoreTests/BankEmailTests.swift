import Foundation
import Testing
@testable import DaijinCore

/// Every alert here is SYNTHETIC: written for these tests, with invented
/// merchants, numbers and amounts. None is a real or redacted bank email, so
/// none of them may mark a format as proven.
enum SyntheticMail {
    static let axisSender = "Axis Bank Alerts <alerts@axisbank.com>"
    static let hsbcSender = "HSBC <alerts@mail.hsbc.co.in>"
    static let axisPass = "mx.google.com; dkim=pass header.i=@axisbank.com header.s=a; spf=pass; dmarc=pass header.from=axisbank.com"
    static let hsbcPass = "mx.google.com; dkim=pass header.i=@mail.hsbc.co.in; dmarc=pass header.from=hsbc.co.in"

    static let axisSummary = """
        Dear Customer,

        Here's the summary of your transaction:

        Transaction Amount: INR 1,23,456.78
        Merchant Name: BLUE TOKAI COFFEE
        Axis Bank Credit Card No. XX4321
        Date & Time: 15-12-2026, 13:05:22 IST
        Available Limit*: INR 2,00,000.00
        Total Credit Limit*: INR 4,00,000.00

        Never share your OTP, CVV or PIN with anyone. Call 1860 419 5555 for help.
        If this transaction was not initiated by you, SMS BLOCK 4321 to 910000000000.
        """
    static let axisUsage = "Dear Customer, Thank you for using your Card no. XX4321 for INR 425.00 at CAFE MOCHA on 15-12-2026 13:05:22 IST. Available limit is INR 88,000.00."
    static let axisSpent = "INR 425 spent on your Axis Bank Credit Card ending with 4321 at CAFE MOCHA on 15-12-26, 01:05 PM. Reward points balance: 1,200."
    static let axisUPI = """
        Dear Customer,
        INR 340.50 has been debited from your A/c no. XX0043 on 15-12-2026 at 08:55:10 IST.
        Transaction Info: UPI/P2M/512345678901/LAKSHMI STORES
        Available balance: INR 12,000.00
        """
    static let axisRefund = "Dear Customer, INR 899.00 has been credited to your Axis Bank Credit Card no. XX4321 towards refund from MYNTRA on 15-12-2026 10:05:00."
    static let axisDecline = "Dear Customer, your transaction of INR 1,850.00 at BOOKMYSHOW on your Axis Bank Credit Card no. XX4321 on 15-12-2026 19:12:00 has been declined due to incorrect PIN."
    static let hsbcUsed = "Dear Customer, Your HSBC Credit Card no ending with 9876,has been used for INR 1,425.00 for payment to THIRD WAVE COFFEE on 15 Dec 2026 at 11:20. If you did not make this payment call us."
    static let hsbcUPI = "INR 500.00 has been debited from your HSBC account XXXXXX9001 for UPI payment to Ananya Rao on 15 Dec 2026 at 21:10. UPI Ref No 612345678901."
    static let hsbcRefund = "Dear Customer, INR 250.00 has been credited to your HSBC Credit Card ending with 9876 as refund from ZOMATO on 15 Dec 2026."
    static let hsbcDecline = "Dear Customer, a transaction for INR 999.00 at FLIPKART on your HSBC Credit Card ending with 9876 was declined on 15 Dec 2026 at 18:30."

    static func html(_ text: String) -> String {
        let rows = text.split(separator: "\n").map { line -> String in
            let line = line.replacing("&", with: "&amp;").replacing("INR ", with: "&#8377;&nbsp;")
            return "<tr><td style=\"padding:0\">\(line)</td></tr>"
        }.joined()
        return """
            <html><head><title>INR 9,99,999 title</title><style>.a{content:"INR 77.00 spent"}</style></head>
            <body><!-- INR 66.00 --><div style="display:none">Pre\u{200B}header INR 55.00</div>
            <img src="https://tracker.example/x.gif"><table>\(rows)</table><script>var a = "INR 44"</script></body></html>
            """
    }
}

@Suite("Reading bank emails (synthetic samples only)")
struct BankEmailTests {
    static let received = Fixture.date(15, 22)

    private func mail(
        _ body: String,
        from sender: String = SyntheticMail.axisSender,
        subject: String = "Transaction alert",
        authentication: String? = SyntheticMail.axisPass,
        html: String? = nil,
        receivedAt: Date = received
    ) -> BankEmail {
        BankEmail(
            mailbox: "mailbox", messageID: "m1", sender: sender, subject: subject,
            authentication: authentication, plainText: body.isEmpty ? nil : body, html: html, receivedAt: receivedAt
        )
    }

    private let reader = BankEmailReader()

    private func payment(_ mail: BankEmail, reader: BankEmailReader = .init(), sourceLocation: SourceLocation = #_sourceLocation) throws -> ObservationCandidate {
        guard case .payment(let candidate) = reader.read(mail) else {
            Issue.record("\(reader.read(mail))", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        return candidate
    }

    // MARK: - Payments

    struct Expected: Sendable {
        var body: String
        var isHSBC = false
        var format: String
        var paise: Int64
        var merchant: String
        var digits: String
        var kind = LedgerEntry.Kind.purchase
        var status = LedgerEntry.Lifecycle.confirmed
        var method = LedgerEntry.PaymentMethod.card
        var reference: String?
        var event: (Int, Int)?
    }

    static let samples: [Expected] = [
        .init(body: SyntheticMail.axisSummary, format: "axis.card.summary", paise: -1_23_456_78, merchant: "BLUE TOKAI COFFEE", digits: "4321", event: (13, 5)),
        .init(body: SyntheticMail.axisUsage, format: "axis.card.usage", paise: -425_00, merchant: "CAFE MOCHA", digits: "4321", event: (13, 5)),
        .init(body: SyntheticMail.axisSpent, format: "axis.card.spent", paise: -425_00, merchant: "CAFE MOCHA", digits: "4321", event: (13, 5)),
        .init(body: SyntheticMail.axisUPI, format: "axis.account.debit", paise: -340_50, merchant: "LAKSHMI STORES", digits: "0043", method: .upi, reference: "512345678901", event: (8, 55)),
        .init(body: SyntheticMail.axisRefund, format: "axis.card.refund", paise: 899_00, merchant: "MYNTRA", digits: "4321", kind: .refund, event: (10, 5)),
        .init(body: SyntheticMail.axisDecline, format: "axis.card.decline", paise: -1_850_00, merchant: "BOOKMYSHOW", digits: "4321", status: .failed, event: (19, 12)),
        .init(body: SyntheticMail.hsbcUsed, isHSBC: true, format: "hsbc.card.usage", paise: -1_425_00, merchant: "THIRD WAVE COFFEE", digits: "9876", event: (11, 20)),
        .init(body: SyntheticMail.hsbcUPI, isHSBC: true, format: "hsbc.account.debit", paise: -500_00, merchant: "Ananya Rao", digits: "9001", kind: .unresolved, method: .upi, reference: "612345678901", event: (21, 10)),
        .init(body: SyntheticMail.hsbcRefund, isHSBC: true, format: "hsbc.card.refund", paise: 250_00, merchant: "ZOMATO", digits: "9876", kind: .refund),
        .init(body: SyntheticMail.hsbcDecline, isHSBC: true, format: "hsbc.card.decline", paise: -999_00, merchant: "FLIPKART", digits: "9876", status: .failed, event: (18, 30)),
    ]

    @Test("Reads each format as plain text, as HTML, and forwarded", arguments: samples.indices, ["plain", "html", "apple", "gmail"])
    func formats(index: Int, shape: String) throws {
        let expected = Self.samples[index]
        let sender = expected.isHSBC ? SyntheticMail.hsbcSender : SyntheticMail.axisSender
        let pass = expected.isHSBC ? SyntheticMail.hsbcPass : SyntheticMail.axisPass
        let me = "Me <someone@icloud.com>"
        let message: BankEmail = switch shape {
        case "plain": mail(expected.body, from: sender, authentication: pass)
        case "html": mail("", from: sender, authentication: pass, html: SyntheticMail.html(expected.body))
        case "apple": mail(Self.appleForward(expected.body, sender), from: me, subject: "Fwd: Alert", authentication: nil)
        default: mail(Self.gmailForward(expected.body, sender), from: me, subject: "Fwd: Alert", authentication: nil)
        }

        let candidate = try payment(message)
        #expect(candidate.parserVersion.hasPrefix(expected.format + "/"))
        #expect(candidate.amount == .inr(paise: expected.paise))
        #expect(candidate.merchantText == expected.merchant)
        #expect(candidate.accountHint?.digits == expected.digits)
        #expect(candidate.accountHint?.issuer == (expected.isHSBC ? .hsbc : .axis))
        #expect(candidate.kind == expected.kind && candidate.status == expected.status)
        #expect(candidate.paymentMethod == expected.method)
        #expect(candidate.referenceValue == expected.reference)
        #expect(candidate.isEventTimeExact == (expected.event != nil))
        if let (hour, minute) = expected.event {
            let parts = Fixture.calendar.dateComponents([.day, .hour, .minute], from: candidate.eventAt)
            #expect(parts.day == 15 && parts.hour == hour && parts.minute == minute)
        }
        #expect(candidate.receivedAt == Self.received)
        // Nothing here has passed against a real sample.
        #expect(candidate.needsCheck)
    }

    static func appleForward(_ body: String, _ sender: String) -> String {
        "Sent from my iPhone\n\nBegin forwarded message:\n\n"
            + "From: \(sender)\nDate: 15 December 2026 at 1:06:00 PM IST\nTo: someone@icloud.com\nSubject: Alert\n\n\(body)"
                .split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
    }

    static func gmailForward(_ body: String, _ sender: String) -> String {
        "---------- Forwarded message ---------\nFrom: \(sender)\nDate: Tue, 15 Dec 2026 at 13:06\nSubject: Alert\nTo: <someone@icloud.com>\n\n\n\(body)"
    }

    // MARK: - Trust

    @Test("Automatic only for a proven format from a sender Gmail vouches for")
    func trust() throws {
        let proven = BankEmailReader(provenFormats: ["axis.card.summary"])
        func needsCheck(_ mail: BankEmail) throws -> Bool { try payment(mail, reader: proven).needsCheck }
        let body = SyntheticMail.axisSummary

        #expect(try !needsCheck(mail(body)))
        #expect(try needsCheck(mail(SyntheticMail.axisUsage))) // Another format of the same bank.
        #expect(try needsCheck(mail(body, authentication: nil)))
        #expect(try needsCheck(mail(body, authentication: "mx.google.com; dkim=fail header.i=@axisbank.com")))
        #expect(try needsCheck(mail(body, authentication: "mx.google.com; dkim=pass header.i=@evil-axisbank.com")))
        // Only Gmail's own verdict counts, not one the sender wrote.
        #expect(try needsCheck(mail(body, authentication: "evil.example; dkim=pass header.i=@axisbank.com")))
        // A forwarded From line is a clue, never proof.
        #expect(try needsCheck(mail(Self.gmailForward(body, SyntheticMail.axisSender), from: "Me <me@icloud.com>")))
    }

    @Test("Look-alike senders are not the bank", arguments: [
        "alerts@axisbank.com.evil.example", "alerts@notaxisbank.com", "\"alerts@axisbank.com\" <x@evil.example>", "", "Axis Bank",
    ])
    func impostors(sender: String) {
        #expect(reader.read(mail(SyntheticMail.axisSummary, from: sender)) == .ignored(.unrelated))
    }

    // MARK: - Not payments

    @Test("Recognizes what is not a payment", arguments: [
        ("482913 is your OTP for transaction of INR 5,000.00 at AMAZON on card XX4321.", IgnoredReason.oneTimePassword),
        ("OTP for your transaction of INR 5,000.00 at AMAZON on Axis Bank Credit Card no. XX4321 is 482913. Do not share it.", .oneTimePassword),
        ("Your one-time password is\n482913\nfor INR 425.00 spent on your credit card no. XX4321 at CAFE on 15-12-2026.", .oneTimePassword),
        ("Get INR 500 cashback when you spend INR 5,000 on your Axis Bank Credit Card at MYNTRA. T&C apply.", .notAPayment),
        ("Upgrade to a new card and earn up to Rs. 10,000 in vouchers!", .notAPayment),
        ("Your Netflix subscription of INR 649.00 will be debited from your card XX4321 on 21-12-2026.", .upcoming),
        ("We have received a payment of INR 12,500.00 towards your Axis Bank Credit Card no. XX4321. Thank you.", .cardRepayment),
        ("Payment of INR 12,500.00 has been credited to your credit card ending with 4321.", .cardRepayment),
        ("Your credit card statement is ready. Total amount due: INR 12,500.00. Minimum amount due: INR 625.00.", .statement),
        ("INR 50,000.00 has been credited to your A/c no. XX0043 on 15-12-2026 by NEFT.", .moneyIn),
        ("Your transaction has been declined because the card is blocked for online use.", .decline),
    ])
    func ignored(body: String, reason: IgnoredReason) {
        #expect(reader.read(mail(body)) == .ignored(reason))
        #expect(reader.read(mail("", html: SyntheticMail.html(body))) == .ignored(reason))
    }

    @Test("A footer that mentions OTPs or failed payments doesn't hide a purchase")
    func footers() throws {
        let body = SyntheticMail.axisUsage + " If a transaction has failed, any amount debited is returned in 7 days. Never share your OTP or PIN."
        #expect(try payment(mail(body)).status == .confirmed)
    }

    @Test("Unknown mail is unrelated, and an alert in an unknown layout is flagged, not guessed")
    func unknown() {
        #expect(reader.read(mail(SyntheticMail.axisUsage, from: "news@example.com")) == .ignored(.unrelated))
        #expect(reader.read(mail("INR 700.00 was debited in a layout nobody has seen.")) == .ignored(.unreadable))
        #expect(reader.read(mail("")) == .ignored(.unreadable))
    }

    @Test("An amount that isn't clear is never guessed", arguments: ["INR 1,2,34.00", "INR 425.505", "INR 0.00", "INR 99,99,99,99,999.00"])
    func unclearAmounts(amount: String) {
        let body = SyntheticMail.axisUsage.replacing("INR 425.00", with: amount)
        #expect(reader.read(mail(body)) == .ignored(.unreadable))
    }

    @Test("Two different purchases in one mail are not reduced to one")
    func digest() {
        let body = SyntheticMail.axisUsage + "\n" + SyntheticMail.axisUsage.replacing("425.00", with: "77.00")
        #expect(reader.read(mail(body)) == .ignored(.unreadable))
        let chain = Self.gmailForward(SyntheticMail.axisUsage + "\n\n" + Self.gmailForward(SyntheticMail.hsbcUsed, SyntheticMail.hsbcSender), SyntheticMail.axisSender)
        #expect(reader.read(mail(chain, from: "me@icloud.com", authentication: nil)) == .ignored(.unreadable))
    }

    @Test("Two purchases of the same amount in one mail are flagged, and one printed twice is not")
    func equalAmountsInOneMail() throws {
        let usage = SyntheticMail.axisUsage
        for other in [usage.replacing("CAFE MOCHA", with: "BOOK CLUB"), usage.replacing("13:05:22", with: "17:45:00")] {
            #expect(reader.read(mail(usage + "\n" + other)) == .ignored(.unreadable))
        }
        let summary = SyntheticMail.axisSummary
        #expect(reader.read(mail(summary + "\n" + summary.replacing("BLUE TOKAI COFFEE", with: "BOOK CLUB"))) == .ignored(.unreadable))
        #expect(try payment(mail(usage + "\n" + usage)).amount == .inr(paise: -425_00))
    }

    @Test("A payment in a layout nobody has seen is never called \"not a payment\"", arguments: [
        "Transaction Value: INR 500.00\nShop: SWIGGY\nAxis Bank Credit Card No. XX4321\nOn: 15-12-2026",
        "Thank you for using your Card no. XX4321 for JPY 5400 at TOKYO METRO on 15-12-2026 13:05:22 IST.",
        "Your card ending with 4321 was tapped at DMART, Rs. 712.",
    ])
    func unseenLayouts(body: String) {
        #expect(reader.read(mail(body)) == .ignored(.unreadable))
    }

    @Test("Quoted history under a reply is not read as a new purchase")
    func quotedHistory() {
        let body = "We have updated your address.\n\nOn 15 Dec 2026, Axis Bank wrote:\n> \(SyntheticMail.axisUsage)"
        #expect(reader.read(mail(body)) == .ignored(.notAPayment))
    }

    @Test("A debit that also says it failed is kept, but never automatic")
    func conflicting() throws {
        let proven = BankEmailReader(provenFormats: ["axis.account.debit"])
        let body = SyntheticMail.axisUPI + "\nYour UPI payment was unsuccessful."
        #expect(try payment(mail(body), reader: proven).needsCheck)
    }

    @Test("Person-to-person UPI stays undecided, and a foreign amount keeps its currency")
    func kinds() throws {
        let person = SyntheticMail.axisUPI.replacing("P2M", with: "P2A").replacing("LAKSHMI STORES", with: "ANANYA RAO")
        #expect(try payment(mail(person)).kind == .unresolved)
        let foreign = try payment(mail(SyntheticMail.axisUsage.replacing("INR 425.00", with: "USD 20.00")))
        #expect(foreign.amount == Money(minorUnits: -20_00, currencyCode: "USD") && foreign.needsCheck)
    }

    @Test("Digits come from the last printed group only", arguments: [
        ("XX4321", "4321"), ("XXXX XXXX XXXX 4321", "4321"), ("5123 45XX XXXX 4321", "4321"), ("XXXX XXXX 12 34", "34"), ("5123456789014321", "4321"),
    ])
    func maskedNumbers(printed: String, digits: String) throws {
        #expect(try payment(mail(SyntheticMail.axisUsage.replacing("XX4321", with: printed))).accountHint?.digits == digits)
    }

    @Test("An impossible date falls back to arrival and asks")
    func dates() throws {
        for wrong in ["45-12-2026 13:05:22", "15-12-2029 13:05:22"] {
            let candidate = try payment(
                mail(SyntheticMail.axisUsage.replacing("15-12-2026 13:05:22", with: wrong)),
                reader: BankEmailReader(provenFormats: ["axis.card.usage"])
            )
            #expect(candidate.eventAt == Self.received && !candidate.isEventTimeExact && candidate.needsCheck)
        }
    }

    // MARK: - Proof

    /// The gate for automatic imports: a format is proven only with a redacted
    /// real sample in `RedactedSamples/`, which is kept out of the public repo.
    @Test("Every proven format has a redacted real sample that reads correctly")
    func provenFormatsHaveSamples() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "RedactedSamples")
        for format in BankEmailReader.provenFormats {
            let sample = try RedactedSample(contentsOf: folder.appending(path: "\(format).txt"))
            let candidate = try payment(sample.mail)
            #expect(candidate.parserVersion.hasPrefix(format + "/"))
            #expect(candidate.amount == sample.amount && candidate.merchantText == sample.merchant)
        }
        #expect(BankEmailReader.provenFormats.isSubset(of: BankEmailReader.formatIDs))
    }

    @Test("The shared parser boundary returns a candidate, nothing, or an error")
    func boundary() throws {
        let parser = BankEmailParser(mail: mail(""), reader: reader)
        #expect(try parser.candidate(from: SyntheticMail.axisUsage, receivedAt: Self.received, accountID: Fixture.card.id)?.accountID == Fixture.card.id)
        #expect(try parser.candidate(from: "Win a car!", receivedAt: Self.received, accountID: nil) == nil)
        #expect(throws: BankEmailParser.Unreadable.self) {
            try parser.candidate(from: "INR 700.00 was debited somehow.", receivedAt: Self.received, accountID: nil)
        }
    }
}

/// `RedactedSamples/<format>.txt`: two lines saying what must be read
/// (`Amount: -425.00`, `Merchant: CAFE`), then the redacted mail with its
/// `From`, `Subject` and `Received` headers, a blank line, and the body.
struct RedactedSample {
    var mail: BankEmail
    var amount: Money
    var merchant: String

    init(contentsOf url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        let split = try #require(text.range(of: "\n\n"))
        var headers: [String: String] = [:]
        for line in text[..<split.lowerBound].split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { headers[parts[0]] = parts[1] }
        }
        let body = String(text[split.upperBound...])
        let isHTML = body.contains("</")
        let printedAmount = try #require(headers["Amount"])
        amount = try #require(Money.parseINR(printedAmount))
        merchant = try #require(headers["Merchant"])
        mail = BankEmail(
            mailbox: "sample", messageID: "sample", sender: headers["From"] ?? "", subject: headers["Subject"] ?? "",
            authentication: headers["Authentication-Results"], plainText: isHTML ? nil : body, html: isHTML ? body : nil,
            receivedAt: try Date(headers["Received"] ?? "", strategy: .iso8601)
        )
    }
}
