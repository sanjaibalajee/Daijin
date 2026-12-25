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
    static let hsbcTransaction = "Dear Customer,\nWe’re writing to confirm that your HSBC Credit Card xx9876 was used for a transaction of INR 612.40 at BOOK CLUB on 15/12/26.\nAvailable limit: INR 90000.00\nAmount due: INR 10000.00\nIf you did not make this transaction, please contact us."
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
        .init(body: SyntheticMail.hsbcTransaction, isHSBC: true, format: "hsbc.card.usage", paise: -612_40, merchant: "BOOK CLUB", digits: "9876"),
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
        // A forward says when the bank sent the alert.
        #expect(candidate.receivedAt == (["plain", "html"].contains(shape) ? Self.received : Fixture.date(15, 13, 6)))
        // Counts by itself only when a real sample passed and the bank signed it.
        #expect(candidate.needsCheck == !(["plain", "html"].contains(shape) && BankEmailReader.provenFormats.contains(expected.format)))
    }

    static func appleForward(_ body: String, _ sender: String) -> String {
        "Sent from my iPhone\n\nBegin forwarded message:\n\n"
            + "From: \(sender)\nDate: 15 December 2026 at 1:06:00 PM IST\nTo: someone@icloud.com\nSubject: Alert\n\n\(body)"
                .split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
    }

    static func gmailForward(_ body: String, _ sender: String) -> String {
        "---------- Forwarded message ---------\nFrom: \(sender)\nDate: Tue, 15 Dec 2026 at 13:06\nSubject: Alert\nTo: <someone@icloud.com>\n\n\n\(body)"
    }

    @Test("A forwarded alert counts from when the bank sent it", arguments: [
        ("15 December 2026 at 7:03:10\u{202F}PM IST", true, true), ("December 15, 2026 at 7:03:10 PM GMT+5:30", true, true),
        ("Tue, 15 Dec 2026 at 19:03", true, false), ("Tue, Dec 15, 2026 at 7:03 PM", true, false),
        // Another zone, a later day, and no date at all prove nothing.
        ("15 December 2026 at 7:03:10 PM PST", false, false), ("17 December 2026 at 7:03:10 PM IST", false, false), ("yesterday", false, false),
    ])
    func forwardedDate(line: String, isRead: Bool, hasSeconds: Bool) throws {
        let body = Self.appleForward(SyntheticMail.hsbcTransaction, SyntheticMail.hsbcSender)
            .replacing("15 December 2026 at 1:06:00 PM IST", with: line)
        // Forwarded on, a day later.
        let again = "Begin forwarded message:\n\nFrom: Me <me@icloud.com>\nDate: 16 December 2026 at 4:29:37 PM IST\nSubject: Fwd: Alert\n\n" + body
        for text in [body, again] {
            let candidate = try payment(mail(text, from: "Me <me@icloud.com>", authentication: nil, receivedAt: Fixture.date(16, 17)))
            #expect(candidate.amount == .inr(paise: -612_40) && candidate.merchantText == "BOOK CLUB" && !candidate.isEventTimeExact)
            let sent = Fixture.date(15, 19, 3) + (hasSeconds ? 10 : 0)
            #expect(candidate.receivedAt == (isRead ? sent : Fixture.date(16, 17)))
            #expect(candidate.eventAt == (isRead ? sent : Fixture.date(15, 12)))
            #expect((candidate.isSentToTheSecond == true) == hasSeconds)
        }
    }

    /// Layouts seen in real mail, with every name, number and amount made up.
    @Test("Reads the other Axis layouts", arguments: [
        Expected(body: "Dear Asha,\nHere's the summary of your transaction:\nAmount Debited:\nINR 120.00\nAccount Number:\nXX9001\nDate & Time:\n15-12-26, 08:21:42 IST\nTransaction Info:\nUPI/P2M/612345678902/CORNER STORE\nIf this transaction was not initiated by you:\nTo block UPI: SMS BLOCKUPI", format: "axis.account.summary", paise: -120_00, merchant: "CORNER STORE", digits: "9001", method: .upi, reference: "612345678902", event: (8, 21)),
        // All on one line, to a person.
        Expected(body: "Here's the summary of your transaction: Amount Debited: INR 75.50 Account Number: XX9001 Date & Time: 15-12-26, 08:21:42 IST Transaction Info: UPI/P2A/612345678903/ANANYA RAO If this transaction was not initiated by you: To block UPI: SMS BLOCKUPI", format: "axis.account.summary", paise: -75_50, merchant: "ANANYA RAO", digits: "9001", kind: .unresolved, method: .upi, reference: "612345678903", event: (8, 21)),
        Expected(body: "We wish to inform you that INR 340.00 has been debited from your A/c no. XX559001 on 15-12-2026 20:29:24 at PUR/CITY CINEMA LIMITED/037000000000001/444000. Available balance: INR 9000.00. Please SMS BLOCKCARD 4321 if the transaction has not been initiated by you.", format: "axis.account.debit", paise: -340_00, merchant: "CITY CINEMA LIMITED", digits: "9001", method: .card, event: (20, 29)),
        Expected(body: "We wish to inform you that INR 990.00 has been debited from your A/c no. XX559001 on 15-12-2026 10:12:58 at /WWW BOOKS IN/89000001/391000. Available balance: INR 9000.00.", format: "axis.account.debit", paise: -990_00, merchant: "WWW BOOKS IN", digits: "9001", method: .card, event: (10, 12)),
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been debited with INR 47,000.25 on 15-12-2026 10:10:41 IST by CreditCard Payment XX 4321. To check your available balance, please click here.", format: "axis.account.debited", paise: -47_000_25, merchant: "CreditCard Payment XX 4321", digits: "9001", kind: .cardRepayment, method: .bankTransfer, event: (10, 10)),
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been debited with INR 5000.00 on 15-12-26 18:36:07 IST by IMPS/P2A/612345678904/RAVI. To check your available balance, please click here.", format: "axis.account.debited", paise: -5_000_00, merchant: "RAVI", digits: "9001", kind: .unresolved, method: .bankTransfer, event: (18, 36)),
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been credited with INR 151.90 on 15-12-2026 at 16:00:34 IST by REFUND/Sample Payments. To check your available balance, please click here.", format: "axis.account.refund", paise: 151_90, merchant: "Sample Payments", digits: "9001", kind: .refund, method: .bankTransfer, event: (16, 0)),
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been credited with INR 90.00 on 15-12-2026 at 16:00:34 IST by PUR REV/15-12-26. To check your available balance, please click here.", format: "axis.account.refund", paise: 90_00, merchant: "", digits: "9001", kind: .refund, method: .bankTransfer, event: (16, 0)),
        Expected(body: "Amount Credited: INR 151.90\nAccount Number: XX9001\nDate & Time: 15-12-26, 16:00:34 IST\nTransaction Info: REFUND/Sample Payments\nFeel free to connect with us.", format: "axis.account.refunded", paise: 151_90, merchant: "Sample Payments", digits: "9001", kind: .refund, method: .bankTransfer, event: (16, 0)),
        // The bank gives back a UPI payment that failed. Only with that payment here
        // does it take anything off, so by itself it is money in.
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been credited with INR 60.00 on 15-12-2026 at 16:00:34 IST by UPI/CRADJ/612345678905/15-12-26. To check your available balance, please click here.", format: "axis.account.reversal", paise: 60_00, merchant: "", digits: "9001", kind: .income, method: .upi, reference: "612345678905", event: (16, 0)),
        // From a shop, for a reason only the user knows.
        Expected(body: "We wish to inform you that your A/c no. XX9001 has been credited with INR 75.00 on 15-12-2026 at 16:00:34 IST by UPI/P2M/612345678906/CORNER STORE/SBIN. To check your available balance, please click here.", format: "axis.account.shop", paise: 75_00, merchant: "CORNER STORE", digits: "9001", kind: .refund, method: .upi, reference: "612345678906", event: (16, 0)),
        Expected(body: "Amount Credited: INR 75.00\nAccount Number: XX9001\nDate & Time: 15-12-26, 16:00:34 IST\nTransaction Info: UPI/P2M/612345678906/CORNER STORE/SBIN/UPI\nFeel free to connect with us.", format: "axis.account.shops", paise: 75_00, merchant: "CORNER STORE", digits: "9001", kind: .refund, method: .upi, reference: "612345678906", event: (16, 0)),
        Expected(body: "Here's the summary of your Axis Bank Credit Card transaction: Transaction amount (INR): INR 3400 Merchant name: Sample Stays Axis Bank Credit Card No.: XX4321 Date and time: 15-12-2026 21:54:06 IST Available limit (INR): 5000.32", format: "axis.card.summary", paise: -3_400_00, merchant: "Sample Stays", digits: "4321", event: (21, 54)),
        Expected(body: "Here's the summary of the reversal of your transaction:\nTransaction Amount:\nINR 12\nMerchant Name:\nHARBOUR CAFE\nAxis Bank Credit Card No.\nXX4321\nDate & Time:\n15-12-26, 10:46:51 IST\nTransaction Status:\nREVERSED", format: "axis.card.reversal", paise: 12_00, merchant: "HARBOUR CAFE", digits: "4321", kind: .refund, event: (10, 46)),
        Expected(body: "Please note that transaction attempt for INR 59 on your Axis Bank Credit Card no. XX4321 has been declined due to security reasons.", format: "axis.card.decline", paise: -59_00, merchant: "", digits: "4321", status: .failed),
        Expected(body: "We wish to inform you that the transaction of INR 3000 on your Card no. XX4321 has declined due to insufficient balance. Available limit (INR): 170.61.", format: "axis.card.decline", paise: -3_000_00, merchant: "", digits: "4321", status: .failed),
    ])
    func moreAxisLayouts(expected: Expected) throws {
        let candidate = try payment(mail(expected.body))
        #expect(candidate.parserVersion == expected.format + "/1" && candidate.amount == .inr(paise: expected.paise))
        #expect(candidate.merchantText == expected.merchant && candidate.accountHint?.digits == expected.digits)
        #expect(candidate.kind == expected.kind && candidate.paymentMethod == expected.method && candidate.status == expected.status)
        #expect(candidate.referenceValue == expected.reference)
        #expect(candidate.needsCheck != BankEmailReader.provenFormats.contains(expected.format))
        if let event = expected.event {
            let parts = Fixture.calendar.dateComponents([.hour, .minute], from: candidate.eventAt)
            #expect(parts.hour == event.0 && parts.minute == event.1 && candidate.isEventTimeExact)
        }
    }

    @Test("Mail about a payment that hasn't happened, or isn't one, adds nothing", arguments: [
        ("Here's the summary of your upcoming AutoPay transaction:\nTransaction Amount:\nINR 694.07\nMerchant Name:\nSample App\nTo be debited by:\n16-12-2026\nAxis Bank card No.\nXX4321\nAutoPay ID:\nAbc12", IgnoredReason.upcoming),
        ("Your recent transaction of INR 60.87 on your Debit Card no. XX9456 was declined as your online shopping limit is not updated.", .decline),
    ])
    func notYetPayments(body: String, reason: IgnoredReason) {
        #expect(reader.read(mail(body)) == .ignored(reason))
    }

    @Test("Small and foreign amounts keep their value", arguments: [
        ("USD .67", Int64(-67), "USD"), ("HKD 1", -1_00, "HKD"), ("INR .50", -50, "INR"), ("Rs.500", -500_00, "INR"),
    ])
    func smallAmounts(text: String, minor: Int64, currency: String) throws {
        let body = "Transaction Amount:\n\(text)\nMerchant Name:\nSHOP\nAxis Bank Credit Card No.\nXX4321\nDate & Time:\n15-12-2026, 10:46:01 IST"
        #expect(try payment(mail(body)).amount == Money(minorUnits: minor, currencyCode: currency))
    }

    @Test("An alert that arrives just after midnight stays on the day it prints")
    func midnight() throws {
        let midnight = Fixture.date(16, 0)
        #expect(try payment(mail(SyntheticMail.hsbcTransaction, from: SyntheticMail.hsbcSender, receivedAt: midnight + 8)).eventAt == midnight - 1)
        // Hours later, only the day is known.
        #expect(try payment(mail(SyntheticMail.hsbcTransaction, from: SyntheticMail.hsbcSender, receivedAt: midnight + 3_600)).eventAt == Fixture.date(15, 12))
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

    @Test("A signed alert in a proven format counts without a check, and the same one unsigned doesn't", arguments: [
        (SyntheticMail.axisSummary, false), (SyntheticMail.axisUPI, false), (SyntheticMail.axisDecline, false), (SyntheticMail.hsbcTransaction, true),
    ])
    func provenByDefault(body: String, isHSBC: Bool) throws {
        let sender = isHSBC ? SyntheticMail.hsbcSender : SyntheticMail.axisSender
        let pass = isHSBC ? SyntheticMail.hsbcPass : SyntheticMail.axisPass
        #expect(try !payment(mail(body, from: sender, authentication: pass)).needsCheck)
        #expect(try payment(mail(body, from: sender, authentication: nil)).needsCheck)
        // A bank can only vouch for its own mail.
        #expect(try payment(mail(body, from: sender, authentication: isHSBC ? SyntheticMail.axisPass : SyntheticMail.hsbcPass)).needsCheck)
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

    @Test("Money from a person is money in, and money back from a shop is never dismissed")
    func credited() throws {
        let body = "Here's the summary of your transaction:\nAmount Credited:\nINR 20.50\nAccount Number:\nXX9001\nDate & Time:\n15-12-26, 15:02:08 IST\nTransaction Info:\nUPI/P2A/612345678901/ANANYA RAO/ABCD/UPI"
        let arrived = try payment(mail(body, subject: "INR 20.50 was credited to your A/c."))
        #expect(arrived.kind == .income && arrived.amount == .inr(paise: 20_50) && arrived.accountHint?.digits == "9001")
        let returned = try payment(mail(body.replacing("P2A", with: "P2M")))
        #expect(returned.kind == .refund && returned.needsCheck)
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
        // CRED pays card bills, which are no spending.
        guard case .payment(let cred) = reader.read(mail(SyntheticMail.axisUPI.replacing("LAKSHMI STORES", with: "CRED Club"))) else {
            Issue.record()
            return
        }
        #expect(cred.kind == .unresolved)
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
    /// Runs wherever that folder exists, so a public copy without it still passes.
    @Test("Every proven format has a redacted real sample that reads correctly", .enabled(if: RedactedSample.areHere))
    func provenFormatsHaveSamples() throws {
        let folder = RedactedSample.folder
        for format in BankEmailReader.provenFormats {
            let sample = try RedactedSample(contentsOf: folder.appending(path: "\(format).txt"))
            let candidate = try payment(sample.mail)
            #expect(candidate.parserVersion.hasPrefix(format + "/"))
            #expect(candidate.amount == sample.amount && candidate.merchantText == sample.merchant)
            #expect(!candidate.parserVersion.hasSuffix("?"))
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
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "RedactedSamples", directoryHint: .isDirectory)
    static let areHere = FileManager.default.fileExists(atPath: folder.path())

    var mail: BankEmail
    var amount: Money
    var merchant: String
    /// Who sent an SMS.
    var sender: String?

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
        sender = headers["Sender"]
        mail = BankEmail(
            mailbox: "sample", messageID: "sample", sender: headers["From"] ?? "", subject: headers["Subject"] ?? "",
            authentication: headers["Authentication-Results"], plainText: isHTML ? nil : body, html: isHTML ? body : nil,
            receivedAt: try Date(headers["Received"] ?? "", strategy: .iso8601)
        )
    }
}
