import Foundation
import Testing
@testable import DaijinCore

/// Every message here is SYNTHETIC: written for these tests, with invented
/// merchants, numbers and amounts. None is a real or redacted bank SMS, so none
/// of them may mark a format as proven.
enum SyntheticSMS {
    static let axisSender = "VM-AXISBK-S"
    static let hsbcSender = "JD-HSBCIN-S"

    static let axisCard = """
        Spent INR 425
        Axis Bank Card no. XX4321
        15-12-26 13:05:22 IST
        CAFE MOCHA
        Avl Limit: INR 88000.50
        Not you? SMS BLOCK 4321 to 910000000000
        """
    static let axisCardSentence = "INR 1,23,456.78 spent on your Axis Bank Credit Card XX4321 at BLUE TOKAI COFFEE on 15-12-26 13:05:22. Avl Limit INR 2,00,000. Not you? Call 18600000000"
    static let axisDebitCard = "INR 750.00 spent on Axis Bank Debit Card XX5544 at BIG MARKET on 15-12-26 18:20:11 IST. Avl bal INR 9,000"
    static let axisUPI = """
        INR 340.50 debited
        A/c no. XX0043
        15-12-26, 08:55:10
        UPI/P2M/512345678901/LAKSHMI STORES
        Not you? SMS BLOCKUPI Cust ID to 910000000000
        Axis Bank
        """
    static let axisUPIPerson = "INR 500.00 debited A/c no. XX0043 15-12-26, 21:10:05 UPI/P2A/612345678901/ANANYA RAO Not you? SMS BLOCKUPI Cust ID to 910000000000 Axis Bank"
    static let axisRefund = "INR 100.00 refund credited to your Axis Bank Credit Card XX4321 from CAFE MOCHA on 16-12-26 10:05:00."
    static let axisDecline = "Transaction of INR 1,850.00 at BOOKMYSHOW on Axis Bank Credit Card XX4321 declined on 15-12-26 19:12:00 due to incorrect PIN."
    static let axisATM = "INR 2,000.00 withdrawn from Axis Bank A/c no. XX0043 on 15-12-26 17:00:00 at ATM INDIRANAGAR. Avl bal INR 7,000"

    static let hsbcCard = "HSBC: Your Credit Card ending with 9876 has been used for INR 1,425.00 at THIRD WAVE COFFEE on 15DEC26 at 11:20. Not you? Call 18000000000"
    static let hsbcDebitCard = "HSBC: INR 640.00 spent using HSBC Debit Card ending 7788 at CITY PHARMACY on 15-Dec-2026 at 12:15."
    static let hsbcUPI = "HSBC: A/c XXXXXX9001 is debited with INR 500.00 on 15DEC26 at 21:10 for UPI to ANANYA RAO (ananya@okbank). Ref 612345678901."
    static let hsbcUPIID = "HSBC: A/c 071-XXXXXX-9001 is debited with INR 60.00 on 15DEC26 for UPI to lakshmi.stores@okbank. Ref 712345678901."
    static let hsbcRefund = "HSBC: INR 250.00 credited to your HSBC Credit Card ending with 9876 as refund from ZOMATO on 15-12-26."
    static let hsbcReversal = "HSBC: INR 500.00 credited to your A/c XXXXXX9001 on 15-12-26 as reversal of failed UPI payment. Ref 612345678901."
    static let hsbcDecline = "HSBC: Transaction for INR 999.00 at FLIPKART on your HSBC Credit Card ending with 9876 was declined on 15-12-26 at 18:30."
    static let hsbcCardBill = "HSBC: A/c XXXXXX9001 is debited with INR 325.00 on 16DEC26 at 09:00 for Credit Card bill payment. Ref 812345678901."
}

@Suite("Reading bank SMS (synthetic samples only)")
struct BankMessageTests {
    static let received = Fixture.date(16, 11)
    private let reader = BankMessageReader()

    @Test("What CRED was paid for is asked about, since it may be a card's bill")
    func cred() throws {
        guard case .payment(let shop) = read(SyntheticSMS.axisUPI),
              case .payment(let cred) = read(SyntheticSMS.axisUPI.replacing("LAKSHMI STORES", with: "CRED CLUB")),
              case .payment(let other) = read(SyntheticSMS.axisUPI.replacing("LAKSHMI STORES", with: "CREDENCE STORES")) else {
            Issue.record()
            return
        }
        #expect([shop, cred, other].map(\.kind) == [.purchase, .unresolved, .purchase])
    }

    private func read(_ text: String, from sender: String? = nil, reader: BankMessageReader = .init()) -> AlertReading {
        reader.read(BankMessage(text: text, sender: sender, receivedAt: Self.received))
    }

    private func payment(
        _ text: String, from sender: String? = nil, reader: BankMessageReader = .init(), sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ObservationCandidate {
        let reading = read(text, from: sender, reader: reader)
        guard case .payment(let candidate) = reading else {
            Issue.record("\(reading)", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        return candidate
    }

    struct Expected: Sendable {
        var body: String
        var issuer = Account.Issuer.axis
        var format: String
        var paise: Int64
        var merchant: String
        var digits: String
        var instrument = AccountHint.Instrument.card
        var kind = LedgerEntry.Kind.purchase
        var status = LedgerEntry.Lifecycle.confirmed
        var method = LedgerEntry.PaymentMethod.card
        var reference: String?
        var time: String?
        var day = 15
    }

    static let samples: [Expected] = [
        .init(body: SyntheticSMS.axisCard, format: "axis.sms.card.lines", paise: -425_00, merchant: "CAFE MOCHA", digits: "4321", time: "13:05"),
        .init(body: SyntheticSMS.axisCardSentence, format: "axis.sms.card.spent", paise: -1_23_456_78, merchant: "BLUE TOKAI COFFEE", digits: "4321", time: "13:05"),
        .init(body: SyntheticSMS.axisDebitCard, format: "axis.sms.debit.spent", paise: -750_00, merchant: "BIG MARKET", digits: "5544", instrument: .debitCard, time: "18:20"),
        .init(body: SyntheticSMS.axisUPI, format: "axis.sms.account.debit", paise: -340_50, merchant: "LAKSHMI STORES", digits: "0043", instrument: .account, method: .upi, reference: "512345678901", time: "08:55"),
        .init(body: SyntheticSMS.axisUPIPerson, format: "axis.sms.account.debit", paise: -500_00, merchant: "ANANYA RAO", digits: "0043", instrument: .account, kind: .unresolved, method: .upi, reference: "612345678901", time: "21:10"),
        .init(body: SyntheticSMS.axisRefund, format: "axis.sms.card.refund", paise: 100_00, merchant: "CAFE MOCHA", digits: "4321", kind: .refund, time: "10:05", day: 16),
        .init(body: SyntheticSMS.axisDecline, format: "axis.sms.card.decline", paise: -1_850_00, merchant: "BOOKMYSHOW", digits: "4321", status: .failed, time: "19:12"),
        .init(body: SyntheticSMS.axisATM, format: "axis.sms.atm", paise: -2_000_00, merchant: "ATM INDIRANAGAR", digits: "0043", instrument: .account, kind: .ownTransfer, time: "17:00"),
        .init(body: SyntheticSMS.hsbcCard, issuer: .hsbc, format: "hsbc.sms.card.used", paise: -1_425_00, merchant: "THIRD WAVE COFFEE", digits: "9876", time: "11:20"),
        .init(body: SyntheticSMS.hsbcDebitCard, issuer: .hsbc, format: "hsbc.sms.debit.spent", paise: -640_00, merchant: "CITY PHARMACY", digits: "7788", instrument: .debitCard, time: "12:15"),
        .init(body: SyntheticSMS.hsbcUPI, issuer: .hsbc, format: "hsbc.sms.account.debited", paise: -500_00, merchant: "ANANYA RAO", digits: "9001", instrument: .account, kind: .unresolved, method: .upi, reference: "612345678901", time: "21:10"),
        .init(body: SyntheticSMS.hsbcUPIID, issuer: .hsbc, format: "hsbc.sms.account.debited", paise: -60_00, merchant: "lakshmi.stores@okbank", digits: "9001", instrument: .account, kind: .unresolved, method: .upi, reference: "712345678901"),
        .init(body: SyntheticSMS.hsbcRefund, issuer: .hsbc, format: "hsbc.sms.card.refund", paise: 250_00, merchant: "ZOMATO", digits: "9876", kind: .refund),
        .init(body: SyntheticSMS.hsbcReversal, issuer: .hsbc, format: "hsbc.sms.account.refund", paise: 500_00, merchant: "", digits: "9001", instrument: .account, kind: .income, method: .upi, reference: "612345678901"),
        .init(body: SyntheticSMS.hsbcDecline, issuer: .hsbc, format: "hsbc.sms.card.decline", paise: -999_00, merchant: "FLIPKART", digits: "9876", status: .failed, time: "18:30"),
        .init(body: SyntheticSMS.hsbcCardBill, issuer: .hsbc, format: "hsbc.sms.account.debited", paise: -325_00, merchant: "Credit Card bill payment", digits: "9001", instrument: .account, kind: .cardRepayment, method: .bankTransfer, reference: "812345678901", time: "09:00", day: 16),
    ]

    @Test("Reads each kind of message, with and without line breaks", arguments: samples.indices, [false, true])
    func formats(index: Int, flat: Bool) throws {
        let expected = Self.samples[index]
        let candidate = try payment(flat ? expected.body.replacing("\n", with: " ") : expected.body)
        #expect(candidate.parserVersion == expected.format + "/1")
        #expect(candidate.amount == .inr(paise: expected.paise))
        #expect(candidate.merchantText == expected.merchant)
        #expect(candidate.accountHint == AccountHint(issuer: expected.issuer, instrument: expected.instrument, digits: expected.digits))
        #expect(candidate.kind == expected.kind && candidate.status == expected.status)
        #expect(candidate.paymentMethod == expected.method)
        #expect(candidate.referenceValue == expected.reference)
        #expect(candidate.source == .sms && candidate.transport == .shortcut)
        // When it arrived is not when it was paid.
        #expect(candidate.receivedAt == Self.received)
        #expect(candidate.isEventTimeExact == (expected.time != nil))
        let parts = Fixture.calendar.dateComponents([.day, .hour, .minute], from: candidate.eventAt)
        #expect(parts.day == expected.day)
        if let time = expected.time { #expect(String(format: "%02d:%02d", parts.hour!, parts.minute!) == time) }
        // No format has a real sample yet.
        #expect(candidate.needsCheck)
    }

    // MARK: - Dropped

    @Test("Codes, adverts and reminders are never payments", arguments: [
        ("123456 is your OTP for INR 425.00 at CAFE MOCHA on Axis Bank Card XX4321. Do not share it.", IgnoredReason.oneTimePassword),
        ("OTP for txn of INR 425.00 on Axis Bank Card XX4321 at CAFE MOCHA is 123456. Valid for 5 mins.", .oneTimePassword),
        ("Use 4821 as one time password for INR 99 payment. HSBC never asks for it.", .oneTimePassword),
        ("Axis Bank: use code 482113 as OTP to be debited INR 99.", .oneTimePassword),
        ("Get INR 500 off when you spend INR 2,000 with your HSBC Credit Card. T&C apply.", .notAPayment),
        ("Axis Bank: you are eligible for a pre-approved loan of INR 5,00,000. Apply now.", .notAPayment),
        ("Avl bal in Axis Bank A/c XX0043 on 15-12-26 is INR 12,000.00", .notAPayment),
        ("INR 649.00 will be debited from your Axis Bank A/c XX0043 on 20-12-26 for NETFLIX autopay.", .upcoming),
        ("HSBC: auto-debit of INR 1,200.00 for SPOTIFY is scheduled on 20-12-26 from A/c XXXXXX9001.", .upcoming),
        ("Reminder: INR 649.00 for NETFLIX is due on 20-12-26. Axis Bank Credit Card XX4321.", .upcoming),
        ("Axis Bank: UPI mandate for INR 649.00 towards NETFLIX successfully created on A/c XX0043.", .upcoming),
        ("HSBC: UPI payment of INR 500.00 from A/c XXXXXX9001 to ANANYA RAO failed.", .decline),
        ("INR 500.00 debited from Axis Bank A/c XX0043 for a failed UPI transaction will be reversed in 3 days.", .decline),
        ("Axis Bank: autopay of INR 649.00 for NETFLIX could not be processed due to low balance.", .decline),
        ("Your Axis Bank Credit Card XX4321 statement is generated. Total amount due INR 325.00, minimum amount due INR 100.00", .statement),
        ("Payment of INR 325.00 has been received towards your Axis Bank Credit Card XX4321.", .cardRepayment),
        ("INR 50,000.00 credited to Axis Bank A/c XX0043 on 15-12-26 by NEFT from ACME.", .moneyIn),
        ("HSBC: Your A/c XXXXXX9001 is credited with INR 50,000.00 on 15DEC26 by NEFT.", .moneyIn),
        ("Avl Limit on Axis Bank Card XX4321 is INR 88,000.00.", .notAPayment),
        ("HSBC: get INR 500 off on your Credit Card ending with 9876. T&C apply.", .notAPayment),
        // May is a month here, not a maybe.
        ("INR 500.00 debited from Axis Bank A/c XX0043 on 15-May-26 for a failed UPI transaction will be reversed in 3 days.", .decline),
        ("HSBC: UPI payment of INR 500.00 on May 15 from A/c XXXXXX9001 to ANANYA RAO failed.", .decline),
        // Another bank's message about a payment to someone at Axis.
        ("Rs.500.00 debited from a/c **1234 on 15-12-26 to VPA merchant@axisbank (UPI Ref No 512345678901)", .unrelated),
    ])
    func dropped(text: String, reason: IgnoredReason) {
        #expect(read(text) == .ignored(reason))
    }

    @Test("A warning about codes doesn't hide a payment")
    func codeWarning() throws {
        let text = SyntheticSMS.axisCardSentence + " Never share your OTP or PIN with anyone."
        #expect(try payment(text).amount == .inr(paise: -1_23_456_78))
    }

    @Test("A footer or a mandate's name doesn't hide a payment that was made", arguments: [
        ("INR 649.00 debited from Axis Bank A/c XX0043 on 15-12-26 towards UPI mandate set up for NETFLIX.", Int64(-649_00)),
        ("HSBC: Your Credit Card ending with 9876 was charged INR 5,000.00 at CROMA on 15-12-26. Convert to EMI on the HSBC app.", -5_000_00),
        ("INR 425.00 spent on Axis Bank Card XX4321 at CAFE MOCHA on 15-12-26. A fee will be charged for foreign purchases.", -425_00),
        ("INR 209.00 debited from A/c no. XX0043 on CITY BOOKS 15-12-2026 13:13:27 IST. Avl bal: INR 900.00 Axis Bank", -209_00),
    ])
    func footers(text: String, paise: Int64) throws {
        #expect(try payment(text).amount == .inr(paise: paise))
    }

    @Test("A payment in unknown words is kept for the user, whatever its footer says", arguments: [
        "Txn of INR 425.00 done on Axis Bank Card XX4321 at CAFE MOCHA on 15-12-26. Avl Limit INR 88000",
        "Axis Bank: INR 5,000.00 paid with Card XX4321 for CROMA. Convert to EMI now.",
        "INR 649.00 debited, Axis Bank A/c XX0043, UPI mandate created for NETFLIX.",
    ])
    func unreadPayments(text: String) {
        #expect(read(text) == .ignored(.unreadable))
    }

    @Test("A decline in May is a decline")
    func declineInMay() throws {
        let text = SyntheticSMS.axisDecline.replacing("15-12-26", with: "15-May-26")
        let reading = reader.read(BankMessage(text: text, sender: nil, receivedAt: Fixture.date(15, 20, month: 5)))
        guard case .payment(let candidate) = reading else { Issue.record("\(reading)"); return }
        #expect(candidate.status == .failed)
    }

    @Test("A phone number in the footer isn't who was paid, and a shop keeps its whole name")
    func payeeNames() throws {
        let bill = "INR 325.00 debited from Axis Bank A/c XX0043 on 16-12-26 for Credit Card bill payment. Not you? SMS BLOCKUPI Cust ID to 910000000000"
        #expect(try payment(bill).kind == .cardRepayment)
        #expect(try payment("INR 425.00 spent on Axis Bank Card XX4321 at NEW BALANCE on 15-12-26. Avl Limit INR 88000").merchantText == "NEW BALANCE")
        #expect(try payment("INR 425.00 spent on Axis Bank Card XX4321 at NEW BALANCE. Avl Limit INR 88000").merchantText == "NEW BALANCE")
    }

    @Test("A date without its year is the last such day, and a time may use dots")
    func shortDates() throws {
        let text = "HSBC: A/c XXXXXX9001 is debited with INR 60.00 on 15DEC at 10.15.30 for UPI to LAKSHMI. Ref 712345678901."
        let candidate = try payment(text)
        #expect(candidate.eventAt == Fixture.date(15, 10, 15) + 30 && candidate.isEventTimeExact)
        #expect(candidate.merchantText == "LAKSHMI")
        #expect(BankDate.day(from: "28DEC", before: Fixture.date(16))! < Fixture.date(1, month: 1))
    }

    @Test("An unknown message is refused or kept for the user, never guessed", arguments: [
        // Looks like money moved, but no format fits.
        ("INR 700.00 was debited somehow. Axis Bank", IgnoredReason.unreadable),
        ("Axis Bank Card XX4321 used at CAFE. INR 425.00", .unreadable),
        // Two amounts, and nothing says which was paid.
        ("INR 425.00 spent on Axis Bank Card XX4321 at CAFE MOCHA on 15-12-26. INR 999.00 spent on Axis Bank Card XX4321 at MYNTRA on 15-12-26.", .unreadable),
        // Bad grouping and a third decimal are not amounts.
        ("INR 12,34 spent on Axis Bank Card XX4321 at CAFE MOCHA on 15-12-26 13:05:22.", .unreadable),
        ("INR 425.005 spent on Axis Bank Card XX4321 at CAFE MOCHA on 15-12-26 13:05:22.", .unreadable),
        // Not from a bank Daijin reads.
        ("INR 425.00 spent on Somebank Card XX4321 at CAFE MOCHA on 15-12-26.", .unrelated),
        ("Dinner at 8?", .unrelated),
        ("", .unrelated),
    ])
    func unknown(text: String, reason: IgnoredReason) {
        #expect(read(text) == .ignored(reason))
    }

    // MARK: - Sender

    @Test("The sender settles the bank, and a private number is never one")
    func senders() throws {
        #expect(read(SyntheticSMS.axisCard, from: "+91 90000 00000") == .ignored(.unrelated))
        // A promotional header.
        #expect(read(SyntheticSMS.axisCard, from: "VM-AXISBK-P") == .ignored(.notAPayment))
        #expect(try payment(SyntheticSMS.hsbcUPI, from: SyntheticSMS.hsbcSender).accountHint?.issuer == .hsbc)
        // Paid from HSBC into Axis: the sender knows whose account it was.
        let text = "A/c XXXXXX9001 is debited with INR 90.00 on 15DEC26 at 10:00 to AXIS BANK LOAN. Ref 612345678901. HSBC"
        #expect(read(text) == .ignored(.unreadable))
        #expect(try payment(text, from: SyntheticSMS.hsbcSender).accountHint?.issuer == .hsbc)
    }

    @Test("Only a proven format from the bank's own sender counts without a check")
    func trust() throws {
        let trusting = BankMessageReader(provenFormats: ["axis.sms.card.lines"])
        #expect(try !payment(SyntheticSMS.axisCard, from: SyntheticSMS.axisSender, reader: trusting).needsCheck)
        #expect(try payment(SyntheticSMS.axisCard, reader: trusting).needsCheck)
        #expect(try payment(SyntheticSMS.axisCardSentence, from: SyntheticSMS.axisSender, reader: trusting).needsCheck)
        #expect(try payment(SyntheticSMS.axisCard + "\nConvert to EMI now", from: SyntheticSMS.axisSender, reader: trusting).needsCheck)
    }

    // MARK: - Numbers

    @Test("Masked digits are never joined into a number", arguments: [
        ("123-456***-010", "010"), ("XX0043", "0043"), ("XXXXXX9001", "9001"), ("071-XXXXXX-9001", "9001"), ("12XXXX34", "34"),
    ])
    func maskedDigits(printed: String, digits: String) throws {
        let text = "HSBC: A/c \(printed) is debited with INR 500.00 on 15DEC26 at 21:10 for UPI to ANANYA RAO. Ref 612345678901."
        #expect(try payment(text).accountHint?.digits == digits)
    }

    @Test("A UPI ID is kept whole, but an account number inside one is not")
    func upiIDs() throws {
        func payee(_ id: String) throws -> String {
            try payment("HSBC: A/c XXXXXX9001 is debited with INR 60.00 on 15DEC26 for UPI to \(id). Ref 712345678901.").merchantText
        }
        #expect(try payee("9000000001@okbank") == "9000000001@okbank")
        #expect(try !payee("50100000000001@HDFC0000001.ifsc.npci").contains("50100000000001"))
    }

    @Test("Without a time the day is kept and marked as inexact")
    func times() throws {
        let earlier = try payment(SyntheticSMS.hsbcUPIID)
        #expect(earlier.eventAt == BankDate.noon(of: Fixture.date(15)) && !earlier.isEventTimeExact)
        let today = try payment(SyntheticSMS.hsbcUPIID.replacing("15DEC26", with: "16DEC26"))
        #expect(today.eventAt == Self.received && !today.isEventTimeExact)
        let impossible = try payment(SyntheticSMS.hsbcUPIID.replacing("15DEC26", with: "31FEB26"))
        #expect(!impossible.isEventTimeExact && impossible.needsCheck)
    }

    @Test("A foreign price keeps its currency")
    func foreign() throws {
        let candidate = try payment(SyntheticSMS.axisCardSentence.replacing("INR 1,23,456.78", with: "USD 12.50"))
        #expect(candidate.amount == Money(minorUnits: -12_50, currencyCode: "USD"))
    }

    @Test("Printing a message by accident shows nothing of it")
    func privacy() {
        let message = BankMessage(text: SyntheticSMS.axisCard, sender: nil, receivedAt: Self.received)
        #expect(!"\(message)".contains("425") && !String(reflecting: message).contains("MOCHA"))
        var dumped = ""
        dump(message, to: &dumped)
        #expect(!dumped.contains("425"))
    }

    /// `RedactedSamples/<format>.txt`: `Amount`, `Merchant`, `Sender` and `Received`
    /// lines, a blank line, and the redacted message. Kept out of the public repo.
    @Test("Every proven format has a redacted real sample that reads correctly")
    func provenFormatsHaveSamples() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "RedactedSamples")
        for format in BankMessageReader.provenFormats {
            let sample = try RedactedSample(contentsOf: folder.appending(path: "\(format).txt"))
            let text = try #require(sample.mail.plainText)
            let message = BankMessage(text: text, sender: sample.sender, receivedAt: sample.mail.receivedAt)
            guard case .payment(let candidate) = reader.read(message) else { Issue.record("\(format)"); continue }
            #expect(candidate.parserVersion.hasPrefix(format + "/"))
            #expect(candidate.amount == sample.amount && candidate.merchantText == sample.merchant)
        }
        #expect(BankMessageReader.provenFormats.isSubset(of: BankMessageReader.formatIDs))
    }

    @Test("Format names are unique across SMS and email, and each has a title")
    func names() {
        let ids = (BankAlertFormat.all + BankAlertFormat.messages).map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ids { #expect(BankAlertFormat.title(forParserVersion: id + "/1") != nil) }
    }
}
