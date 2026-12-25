import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Bank messages in the ledger (synthetic samples only)")
struct MessageLedgerTests {
    static let axisCard = Account(id: .init("axis"), name: "Axis card", kind: .creditCard, issuer: .axis, lastFour: "4321", createdAt: Fixture.date(1, month: 11))
    static let axisBank = Account(id: .init("axisBank"), name: "Axis savings", kind: .bank, issuer: .axis, lastFour: "0043", createdAt: Fixture.date(1, month: 11))
    static let hsbcBank = Account(id: .init("hsbcBank"), name: "HSBC savings", kind: .bank, issuer: .hsbc, lastFour: "9001", createdAt: Fixture.date(1, month: 11))

    static func store(_ channels: SourceChannel...) async throws -> LedgerStore {
        let store = try LedgerStore.inMemory(now: Fixture.now)
        for account in [axisCard, axisBank, hsbcBank] { try await store.saveAccount(account) }
        for channel in channels {
            switch channel {
            case .wallet: try await store.connectWallet(to: axisCard.id, now: Fixture.date(1))
            case .sms, .mail, .walletNotice, .bankNotice: try await store.connectMessages(channel, now: Fixture.date(1))
            case .email: try await store.connectSource(.email, scope: "google-1", label: "Gmail", now: Fixture.date(1))
            }
        }
        return store
    }

    static func sms(_ text: String, at received: Date = Fixture.date(15, 13, 6), id: String = UUID().uuidString) throws -> ObservationCandidate {
        guard case .payment(let candidate) = BankMessageReader().read(BankMessage(text: text, sender: nil, receivedAt: received), id: id) else {
            throw MessageInboxError.notSaved
        }
        return candidate
    }

    static func gmail(_ text: String, at received: Date = Fixture.date(15, 13, 7), id: String = UUID().uuidString) throws -> ObservationCandidate {
        let mail = BankEmail(
            mailbox: "google-1", messageID: id, sender: SyntheticMail.axisSender, subject: "", authentication: SyntheticMail.axisPass,
            plainText: text, html: nil, receivedAt: received
        )
        guard case .payment(let candidate) = BankEmailReader().read(mail) else { throw MessageInboxError.notSaved }
        return candidate
    }

    static func delivery(_ reading: BankDelivery.Reading) throws -> BankDelivery {
        guard case .keep(let delivery) = reading else { throw MessageInboxError.notSaved }
        return delivery
    }

    private func total(_ store: LedgerStore) async throws -> Int64 {
        let total = try await store.spending()
        return total.confirmed.minorUnits + total.awaiting.minorUnits
    }

    private func questions(_ store: LedgerStore) async throws -> Int {
        try await store.reviewItems().count { if case .possibleDuplicate = $0 { true } else { false } }
    }

    private func permutations<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let item = rest.remove(at: index)
            return permutations(rest).map { [item] + $0 }
        }
    }

    // MARK: - Counting once

    @Test("₹425 by tap, SMS, email and statement counts once in all 24 orders, with its refund and the card payment", arguments: [true, false])
    func everyOrder(printsTime: Bool) async throws {
        let text = printsTime ? SyntheticSMS.axisCard
            : "INR 425.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA on 15-12-26. Avl Limit INR 88000"
        let sms = try Self.sms(text)
        #expect(sms.isEventTimeExact == printsTime)
        let email = try Self.gmail(SyntheticMail.axisUsage)
        // Synthetic, with a ₹100 refund and a ₹325 card payment on it as well.
        let statement = try StatementImportTests.card([
            ("15/12/2026", "CAFE MOCHA BENGALURU", -425_00), ("16/12/2026", "PAYMENT RECEIVED - THANK YOU", 325_00),
            ("18/12/2026", "REFUND CAFE MOCHA BENGALURU", 100_00),
        ])
        for order in permutations(["tap", "sms", "email", "statement"]) {
            let store = try await Self.store(.wallet, .sms, .email)
            for source in order {
                switch source {
                case "tap":
                    try await store.record(WalletTap(
                        id: "t", amountText: "₹425.00", merchantText: "Cafe Mocha", cardLabel: nil, time: nil,
                        receivedAt: Fixture.date(15, 13, 5), accountID: Self.axisCard.id
                    ), now: Fixture.now)
                case "sms": try await store.ingest(sms, now: Fixture.now)
                case "email": try await store.ingest(email, now: Fixture.now)
                default: try await store.importStatement(statement, into: Self.axisCard.id, now: Fixture.now)
                }
            }
            let entries = try await store.export().entries
            #expect(entries.count { $0.kind == .purchase } == 1, "\(order)")
            #expect(entries.count { $0.kind == .cardRepayment } == 1, "\(order)")
            #expect(try await total(store) == 325_00, "\(order)")
            #expect(try await questions(store) == 0, "\(order)")
        }
    }

    @Test("A ₹100 refund brings ₹425 to ₹325, and a ₹325 card payment changes nothing")
    func refundAndRepayment() async throws {
        for order in permutations([SyntheticSMS.axisCard, SyntheticSMS.axisRefund, SyntheticSMS.hsbcCardBill]) {
            let store = try await Self.store(.sms)
            for text in order { try await store.ingest(Self.sms(text, at: Fixture.date(16, 11)), now: Fixture.now) }
            #expect(try await store.entryCount() == 3)
            // An unchecked refund takes nothing off yet.
            #expect(try await total(store) == 425_00)
            _ = try await store.acceptAlerts(try await store.export().entries.map(\.id), now: Fixture.now)
            #expect(try await total(store) == 325_00)
        }
        // The card's own message about the payment isn't stored at all.
        guard case .drop(.cardRepayment) = BankDelivery.sms(
            "Payment of INR 325.00 has been received towards your Axis Bank Credit Card XX4321.", sender: nil, receivedAt: Fixture.now
        ) else { Issue.record(); return }
    }

    @Test("Two ₹100 meals at one cafe six hours apart stay two, seen by any mix of sources")
    func twoMeals() async throws {
        func texts(_ time: String) -> (sms: String, email: String) {
            ("Spent INR 100\nAxis Bank Card no. XX4321\n15-12-26 \(time):00 IST\nCAFE MOCHA\nAvl Limit: INR 88000",
             "Thank you for using your Card no. XX4321 for INR 100.00 at CAFE MOCHA on 15-12-2026 \(time):00 IST.")
        }
        let morning = texts("09:00"), evening = texts("15:00")
        let reports: [ObservationCandidate] = [
            try Self.sms(morning.sms, at: Fixture.date(15, 9, 1)), try Self.gmail(morning.email, at: Fixture.date(15, 9, 2)),
            try Self.sms(evening.sms, at: Fixture.date(15, 15, 1)), try Self.gmail(evening.email, at: Fixture.date(15, 15, 2)),
        ]
        for order in permutations(reports) {
            let store = try await Self.store(.sms, .email)
            for report in order { try await store.ingest(report, now: Fixture.now) }
            #expect(try await store.entryCount() == 2)
            #expect(try await total(store) == 200_00)
            #expect(try await questions(store) == 0)
        }
        // One seen only by SMS, the other only by email.
        let store = try await Self.store(.sms, .email)
        try await store.ingest(reports[0], now: Fixture.now)
        try await store.ingest(reports[3], now: Fixture.now)
        #expect(try await store.entryCount() == 2)
    }

    @Test("Two meals whose messages print no time stay two as well")
    func twoMealsWithoutTimes() async throws {
        let text = "INR 100.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA on 15-12-26."
        let store = try await Self.store(.sms)
        try await store.ingest(Self.sms(text, at: Fixture.date(15, 9)), now: Fixture.now)
        try await store.ingest(Self.sms(text, at: Fixture.date(15, 15)), now: Fixture.now)
        #expect(try await total(store) == 200_00)
        #expect(try await questions(store) == 1)
    }

    @Test("The same SMS delivered twice is a question, unless the bank's reference settles it")
    func replays() async throws {
        let store = try await Self.store(.sms)
        try await store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now)
        guard case .needsReview = try await store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now) else { Issue.record(); return }
        #expect(try await questions(store) == 1)
        // An email about it doesn't add a third.
        try await store.ingest(Self.gmail(SyntheticMail.axisUsage), now: Fixture.now)
        #expect(try await store.entryCount() == 2)

        try await store.ingest(Self.sms(SyntheticSMS.axisUPI), now: Fixture.now)
        guard case .needsReview = try await store.ingest(Self.sms(SyntheticSMS.axisUPI), now: Fixture.now) else { Issue.record(); return }
        #expect(try await store.entryCount() == 3)
        #expect(try await questions(store) == 1)
    }

    @Test("A code, a failure and a future debit each add zero")
    func zeros() async throws {
        let store = try await Self.store(.sms)
        let inbox = MessageInbox(directory: .temporaryDirectory.appending(path: UUID().uuidString), channel: .sms)
        try inbox.turnOn()
        for text in [
            "123456 is your OTP for INR 425.00 at CAFE MOCHA on Axis Bank Card XX4321.",
            SyntheticSMS.axisDecline,
            "INR 649.00 will be debited from your Axis Bank A/c XX0043 on 20-12-26 for NETFLIX autopay.",
        ] {
            if case .keep(let delivery) = BankDelivery.sms(text, sender: nil, receivedAt: Fixture.now) { try inbox.save(delivery) }
        }
        // Only the decline is worth keeping, because it can settle a tap.
        #expect(try inbox.waiting().count == 1)
        try await store.importMessages(from: inbox, now: Fixture.now)
        #expect(try await total(store) == 0)
        #expect(try await store.export().entries.map(\.lifecycle) == [.failed])
    }

    @Test("A reversal takes off only what its failed payment added, in both orders")
    func reversals() async throws {
        let alone = try await Self.store(.sms)
        let id = try await #require(alone.ingest(Self.sms(SyntheticSMS.hsbcReversal, at: Fixture.date(16, 11)), now: Fixture.now).entryID)
        _ = try await alone.acceptAlerts([id], now: Fixture.now)
        #expect(try await total(alone) == 0)

        for order in permutations([SyntheticSMS.hsbcUPI, SyntheticSMS.hsbcReversal]) {
            let store = try await Self.store(.sms)
            for text in order { try await store.ingest(Self.sms(text, at: Fixture.date(16, 11)), now: Fixture.now) }
            _ = try await store.acceptAlerts(try await store.export().entries.map(\.id), now: Fixture.now)
            #expect(try await store.entryCount() == 2)
            #expect(try await total(store) == 0, "\(order)")
        }
    }

    private func kinds(_ store: LedgerStore, _ ids: LedgerEntry.ID...) async throws -> [LedgerEntry.Kind] {
        var kinds: [LedgerEntry.Kind] = []
        for id in ids { kinds.append(try await store.entry(id).kind) }
        return kinds
    }
    private static func returned(_ amount: String, on day: Int) throws -> ObservationCandidate {
        try sms("INR \(amount) credited to your Axis Bank A/c no. XX0043 on \(day)-12-26 as reversal of failed UPI payment.", at: Fixture.date(day, 18))
    }

    @Test("Without the bank's number any equal payment came back, but each only once, in every order")
    func unnumberedReversals() async throws {
        let first = try Self.sms(SyntheticSMS.axisUPI)
        let second = try Self.sms(SyntheticSMS.axisUPI.replacing("LAKSHMI STORES", with: "CITY BOOKS").replacing("512345678901", with: "512345678902").replacing("08:55", with: "10:20"))
        let back = try Self.returned("340.50", on: 15), again = try Self.returned("340.50", on: 16)
        #expect([back, again].allSatisfy { $0.referenceValue == nil && $0.kind == .income })
        let cases: [([ObservationCandidate], left: Int64, refunds: Int)] = [
            ([first, second, back], 340_50, 1), ([first, back, again], 0, 1), ([first, second, back, again], 0, 2),
        ]
        for (reports, left, refunds) in cases {
            for order in permutations(reports) {
                let store = try await Self.store(.sms)
                for report in order { try await store.ingest(report, now: Fixture.now) }
                _ = try await store.acceptAlerts(try await store.export().entries.map(\.id), now: Fixture.now)
                #expect(try await store.entryCount() == reports.count)
                #expect(try await total(store) == left)
                #expect(try await store.export().entries.count { $0.kind == .refund } == refunds)
            }
        }
    }

    @Test("What came back follows what the user says the payment was")
    func reversalFollowsAnswers() async throws {
        let store = try await Self.store(.sms)
        let paid = try #require(try await store.ingest(Self.sms(SyntheticSMS.axisUPIPerson), now: Fixture.now).entryID)
        let back = try #require(try await store.ingest(Self.returned("500.00", on: 16), now: Fixture.now).entryID)
        _ = try await store.acceptAlerts([paid, back], now: Fixture.now)
        #expect(try await kinds(store, paid, back) == [.unresolved, .income])

        let spent = try await store.markAsSpending(paid, categoryID: nil, now: Fixture.now)
        #expect(try await store.entry(back).kind == .refund)
        #expect(try await total(store) == 0)
        try await store.undo(spent.undo)
        #expect(try await kinds(store, paid, back) == [.unresolved, .income])

        _ = try await store.markAsSpending(paid, categoryID: nil, now: Fixture.now)
        let deleted = try await store.delete(paid)
        #expect(try await store.entry(back).kind == .income)
        #expect(try await total(store) == 0)
        try await store.undo(deleted.undo)
        #expect(try await store.entry(back).kind == .refund)
        _ = try await store.markAsOwnTransfer(paid, now: Fixture.now)
        #expect(try await store.entry(back).kind == .income)
        #expect(try await total(store) == 0)
    }

    @Test("A payment known only by its day is never joined to one an hour's guess away")
    func noonIsNoTime() async throws {
        let day = try Self.sms("INR 425.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA on 15-12-26.", at: Fixture.date(16, 9))
        let mail = try Self.gmail(SyntheticMail.axisUsage.replacing("13:05", with: "12:05"), at: Fixture.date(15, 12, 6))
        for order in [[day, mail], [mail, day]] {
            let store = try await Self.store(.sms, .email)
            for report in order { try await store.ingest(report, now: Fixture.now) }
            #expect(try await store.entryCount() == 2)
            #expect(try await questions(store) == 1)
        }
    }

    // MARK: - Accounts

    @Test("Debit card and UPI payments known only from SMS enter the right account")
    func accounts() async throws {
        let store = try await Self.store(.sms)
        try await store.ingest(Self.sms(SyntheticSMS.axisUPI), now: Fixture.now)
        try await store.ingest(Self.sms(SyntheticSMS.hsbcUPI), now: Fixture.now)
        let entries = try await store.export().entries
        #expect(Set(entries.map { "\($0.accountID.rawValue) \($0.amountMinor)" }) == ["axisBank -34050", "hsbcBank -50000"])

        // A debit card's digits aren't the account's, so this is asked once.
        #expect(try await store.ingest(Self.sms(SyntheticSMS.axisDebitCard), now: Fixture.now) == .needsAccount)
        let hint = AccountHint(issuer: .axis, instrument: .debitCard, digits: "5544")
        try await store.bind(hint, in: LedgerStore.messageScope, of: .sms, to: Self.axisBank.id, now: Fixture.now)
        let again = SyntheticSMS.axisDebitCard.replacing("BIG MARKET", with: "CITY BOOKS")
        guard case .needsReview(let id) = try await store.ingest(Self.sms(again), now: Fixture.now) else { Issue.record(); return }
        #expect(try await store.entry(id).accountID == Self.axisBank.id)
        #expect(try await store.heldObservations().isEmpty)
    }

    @Test("A debit card never lands on a credit card with the same digits")
    func debitCardDigits() async throws {
        let store = try await Self.store(.sms)
        let text = SyntheticSMS.axisDebitCard.replacing("5544", with: "4321")
        #expect(try await store.ingest(Self.sms(text), now: Fixture.now) == .needsAccount)
    }

    @Test("One answer about a number serves every source, and survives the other being removed")
    func sharedAnswers() async throws {
        let store = try await Self.store(.sms, .email)
        try await store.deleteAccount(Self.axisCard.id)
        let card = Account(id: .init("new"), name: "My card", kind: .creditCard, createdAt: Fixture.now)
        try await store.saveAccount(card)
        try await store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now)
        try await store.ingest(Self.gmail(SyntheticMail.axisUsage), now: Fixture.now)
        #expect(try await store.heldObservations().count == 2)

        // One question that lists the purchase once.
        let questions = try await store.reviewItems()
        guard questions.count == 1, case .unknownAccount(let group) = questions[0] else { Issue.record("\(questions.count)"); return }
        #expect(group.payments.count == 1 && group.atStake == .inr(paise: 425_00))

        // Asked once, and both waiting reports are filed as one purchase.
        let hint = AccountHint(issuer: .axis, instrument: .card, digits: "4321")
        try await store.bind(hint, in: "google-1", of: .email, to: card.id, now: Fixture.now)
        #expect(try await store.heldObservations().isEmpty)
        #expect(try await store.entryCount() == 1)

        try await store.disconnectSource(.email, removingEvidence: true, now: Fixture.now)
        let later = SyntheticSMS.axisCard.replacing("15-12-26 13", with: "16-12-26 10")
        guard case .needsReview(let id) = try await store.ingest(Self.sms(later, at: Fixture.date(16, 10, 6)), now: Fixture.now) else { Issue.record(); return }
        #expect(try await store.entry(id).accountID == card.id)
    }

    @Test("A payment to a person waits for the user, even when the name or number looks like their own")
    func people() async throws {
        let store = try await Self.store(.sms)
        let id = try await #require(store.ingest(Self.sms(SyntheticSMS.axisUPIPerson), now: Fixture.now).entryID)
        _ = try await store.acceptAlerts([id], now: Fixture.now)
        #expect(try await store.entry(id).kind == .unresolved)
        #expect(try await store.reviewItems().contains { if case .unidentifiedPayment = $0 { true } else { false } })

        // To an account ending like the user's own. Still not a transfer by itself.
        let text = "HSBC: A/c XXXXXX9001 is debited with INR 900.00 on 15DEC26 at 10:00 to SAVINGS XX0043. Ref 912345678901."
        let own = try await #require(store.ingest(Self.sms(text), now: Fixture.now).entryID)
        #expect(try await store.entry(own).kind == .unresolved)
        _ = try await store.acceptAlerts([own], now: Fixture.now)
        _ = try await store.markAsOwnTransfer(own, now: Fixture.now)
        #expect(try await store.entry(own).kind == .ownTransfer)
        #expect(try await total(store) == 500_00)
    }

    // MARK: - Mail and Gmail

    @Test("One email from Gmail and from the Mail automation counts once, in both orders", arguments: [
        SyntheticMail.axisUsage, SyntheticMail.axisUPI,
        "INR 425.00 spent on your Axis Bank Credit Card ending with 4321 at CAFE MOCHA on 15-12-2026",
    ])
    func sameEmailTwice(text: String) async throws {
        // Mail often fetches much later than Gmail receives.
        let automation = try Self.delivery(BankDelivery.mail(text, sender: "Axis Bank <alerts@axisbank.com>", subject: nil, receivedAt: Fixture.date(15, 17)))
        for mailFirst in [true, false] {
            let store = try await Self.store(.email, .mail)
            if mailFirst { try await store.record(automation, from: .mail, now: Fixture.now) }
            try await store.ingest(Self.gmail(text), now: Fixture.now)
            if !mailFirst { try await store.record(automation, from: .mail, now: Fixture.now) }
            #expect(try await store.entryCount() == 1)
            #expect(try await questions(store) == 0)
            #expect(try await store.export().observations.count == 2)
        }
    }

    @Test("SMS and email about one purchase through a gateway agree, and two minutes later is another", arguments: [true, false])
    func throughAGateway(smsFirst: Bool) async throws {
        let store = try await Self.store(.sms, .email)
        func pair(_ time: String, _ received: Date) throws -> [ObservationCandidate] {
            let both = try [
                Self.sms("INR 425.00 spent on Axis Bank Card no. XX4321 at AMAZON PAY on 15-12-2026 \(time) IST", at: received),
                Self.gmail("Thank you for using your Card no. XX4321 for INR 425.00 at AMAZON PAY on 15-12-2026 \(time) IST.", at: received + 20),
            ]
            return smsFirst ? both : both.reversed()
        }
        for candidate in try pair("13:05:22", Fixture.date(15, 13, 5) + 30) { try await store.ingest(candidate, now: Fixture.now) }
        #expect(try await store.entryCount() == 1)
        #expect(try await questions(store) == 0)
        for candidate in try pair("13:25:00", Fixture.date(15, 13, 25) + 30) { try await store.ingest(candidate, now: Fixture.now) }
        #expect(try await store.entryCount() == 2)
    }

    @Test("Two real purchases that read alike stay two when both routes bring both")
    func twinsThroughBothRoutes() async throws {
        let text = "INR 100.00 spent on your Axis Bank Credit Card ending with 4321 at CAFE MOCHA on 15-12-2026"
        let store = try await Self.store(.email, .mail)
        for hour in [9, 15] {
            try await store.ingest(Self.gmail(text, at: Fixture.date(15, hour)), now: Fixture.now)
            try await store.record(Self.delivery(BankDelivery.mail(text, sender: "alerts@axisbank.com", subject: nil, receivedAt: Fixture.date(15, hour, 30))), from: .mail, now: Fixture.now)
        }
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 200_00)
    }

    @Test("Mail without a sender's address goes by the bank it names, and a stranger's is refused")
    func mailSenders() throws {
        let named = try Self.delivery(BankDelivery.mail("Axis Bank\n" + SyntheticMail.axisUsage, sender: "Axis Bank Alerts", subject: nil, receivedAt: Fixture.now))
        #expect(named.payment?.needsCheck == true && named.payment?.transport == .localMail)
        guard case .drop(.unrelated) = BankDelivery.mail(SyntheticMail.axisSpent, sender: "x@example.com", subject: nil, receivedAt: Fixture.now)
        else { Issue.record(); return }
    }

    // MARK: - Turning off

    @Test("Turning one source off leaves the others and shared purchases alone", arguments: SourceChannel.allCases, [true, false])
    func turnOff(channel: SourceChannel, removing: Bool) async throws {
        let store = try await Self.store(.wallet, .sms, .email, .mail, .walletNotice, .bankNotice)
        try await store.record(WalletTap(
            id: "t", amountText: "₹425.00", merchantText: "Cafe Mocha", cardLabel: nil, time: nil, receivedAt: Fixture.date(15, 13, 5),
            accountID: Self.axisCard.id
        ), now: Fixture.now)
        try await store.record(Self.delivery(BankDelivery.sms(SyntheticSMS.axisCard, sender: nil, receivedAt: Fixture.date(15, 13, 6))), from: .sms, now: Fixture.now)
        try await store.ingest(Self.gmail(SyntheticMail.axisUsage), now: Fixture.now)
        try await store.record(Self.delivery(BankDelivery.mail(SyntheticMail.axisUsage, sender: "alerts@axisbank.com", subject: nil, receivedAt: Fixture.date(15, 13, 9))), from: .mail, now: Fixture.now)
        for channel in [SourceChannel.walletNotice, .bankNotice] {
            try await store.record(PaymentNoticeTests.notice(channel, at: Fixture.date(15, 13, 6)), from: channel, now: Fixture.now)
        }
        // And one only the bank's SMS told of, and cash.
        try await store.record(Self.delivery(BankDelivery.sms(SyntheticSMS.axisUPI, sender: nil, receivedAt: Fixture.date(15, 9))), from: .sms, now: Fixture.now)
        try await store.add(paise: 50_00, account: Account.defaultCashID)
        #expect(try await store.entryCount() == 3)

        try await store.disconnectSource(channel, removingEvidence: removing, now: Fixture.now)
        for other in SourceChannel.allCases {
            #expect(try await (store.sourceConnection(other) != nil) == (other != channel))
        }
        let removed = removing && channel == .sms ? 340_50 : 0
        #expect(try await total(store) == Int64(425_00 + 340_50 + 50_00 - removed))
        let kept = try await store.export().observations.filter { $0.source != .manual }.count
        #expect(kept == (removing ? (channel == .sms ? 5 : 6) : 7))
    }

    @Test("A late message can't bring back a source that was turned off")
    func lateWrite() async throws {
        let store = try await Self.store(.sms)
        try await store.disconnectSource(.sms, removingEvidence: true, now: Fixture.now)
        let late = try Self.delivery(BankDelivery.sms(SyntheticSMS.axisCard, sender: nil, receivedAt: Fixture.now))
        await #expect(throws: LedgerError.sourceSessionEnded) { try await store.record(late, from: .sms) }
        #expect(try await store.entryCount() == 0)
    }

    // MARK: - Unread messages

    @Test("A payment that couldn't be read waits for its amount, and then joins what is there")
    func unread() async throws {
        let store = try await Self.store(.sms, .email)
        try await store.record(Self.delivery(BankDelivery.sms("INR 700.00 was debited somehow. Axis Bank", sender: nil, receivedAt: Fixture.date(15, 10))), from: .sms, now: Fixture.now)
        #expect(try await total(store) == 0)
        guard case .draft(let draft)? = try await store.reviewItems().first else { Issue.record(); return }
        #expect(draft.source == .sms && draft.merchantText.isEmpty)
        let outcome = try await store.complete(draft, amount: .inr(paise: 700_00), merchant: "Plumber", accountID: Self.axisBank.id, now: Fixture.now)
        let entry = try await store.entry(#require(outcome.entryID))
        #expect(entry.lifecycle == .confirmed && entry.paymentMethod == .bankTransfer && entry.accountID == Self.axisBank.id)
        #expect(try await total(store) == 700_00)
    }

    @Test("An unread message that was a refund takes its amount off")
    func unreadRefund() async throws {
        let store = try await Self.store(.sms)
        try await store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now)
        let text = "Refund of INR 250.00 from ZOMATO has been credited to your Axis Bank card."
        try await store.record(Self.delivery(BankDelivery.sms(text, sender: nil, receivedAt: Fixture.date(15, 18))), from: .sms, now: Fixture.now)
        let draft = try #require(try await store.reviewItems().compactMap { if case .draft(let draft) = $0 { draft } else { nil } }.first)
        try await store.complete(draft, amount: .inr(paise: 250_00), merchant: "Zomato", accountID: Self.axisCard.id, isRefund: true, now: Fixture.now)
        #expect(try await total(store) == 175_00)
    }

    @Test("Undo can't bring back what a removed source had added")
    func undoAfterRemoval() async throws {
        let store = try await Self.store(.sms)
        let id = try await #require(store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now).entryID)
        let undo = try await store.delete(id).undo
        try await store.disconnectSource(.sms, removingEvidence: true, now: Fixture.now)
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(undo) }
        #expect(try await store.entryCount() == 0)
    }

    // MARK: - Paste

    private func paste(_ text: String) throws -> ObservationCandidate {
        guard case .payment(let candidate) = BankPaste.read(text, now: Fixture.now) else { throw MessageInboxError.notSaved }
        return candidate
    }

    @Test("A pasted message is previewed without saving, then added once")
    func pasting() async throws {
        let store = try await Self.store()
        let pasted = try paste(SyntheticSMS.axisCard)
        #expect(pasted.source == .sms && pasted.transport == .paste && !pasted.needsCheck)
        let preview = try await store.preview(pasted, now: Fixture.now)
        #expect(preview.accountID == Self.axisCard.id && preview.alreadyHere == nil)
        #expect(try await store.entryCount() == 0)
        #expect(try await store.export().observations.isEmpty)

        try await store.add(pasted, to: Self.axisCard.id, now: Fixture.now)
        #expect(try await store.add(pasted, to: Self.axisCard.id, now: Fixture.now) == .replay)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        // No source was turned on by it.
        #expect(try await store.sourceConnection(.sms) == nil)
    }

    @Test("Pasting what a source already brought says so and adds nothing to the total")
    func pastingKnown() async throws {
        let store = try await Self.store(.sms, .email)
        try await store.record(Self.delivery(BankDelivery.sms(SyntheticSMS.axisCard, sender: nil, receivedAt: Fixture.date(15, 13, 6))), from: .sms, now: Fixture.now)
        for text in [SyntheticSMS.axisCard, SyntheticMail.axisUsage + " Axis Bank"] {
            let pasted = try paste(text)
            let known = try await store.preview(pasted, now: Fixture.now).alreadyHere
            #expect(known?.entry.amount == .inr(paise: -425_00))
            try await store.add(pasted, to: Self.axisCard.id, now: Fixture.now)
            #expect(try await total(store) == 425_00)
        }
        // The user added these, so turning SMS off leaves them.
        try await store.disconnectSource(.sms, removingEvidence: true, now: Fixture.now)
        #expect(try await total(store) == 425_00)
    }

    @Test("The evening's twin of a morning purchase can be pasted as another")
    func pastingTwin() async throws {
        let text = "INR 100.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA on 16-12-26."
        let store = try await Self.store(.sms)
        try await store.record(Self.delivery(BankDelivery.sms(text, sender: nil, receivedAt: Fixture.date(16, 9))), from: .sms, now: Fixture.now)
        let pasted = try paste(text)
        #expect(try await store.preview(pasted, now: Fixture.now).alreadyHere != nil)
        try await store.add(pasted, to: Self.axisCard.id, asAnother: true, now: Fixture.now)
        #expect(try await store.add(pasted, to: Self.axisCard.id, asAnother: true, now: Fixture.now) == .replay)
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 200_00)
        #expect(try await questions(store) == 0)
    }

    @Test("When something was pasted says nothing about when it was paid")
    func pasteTime() async throws {
        let text = "INR 425.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA on 16-12-26."
        // A tap minutes before the paste, but the message may be from the morning.
        let store = try await Self.store(.wallet)
        try await store.record(WalletTap(
            id: "t", amountText: "₹425.00", merchantText: "Cafe Mocha", cardLabel: nil, time: nil,
            receivedAt: Fixture.now - 600, accountID: Self.axisCard.id
        ), now: Fixture.now)
        try await store.add(paste(text), to: Self.axisCard.id, now: Fixture.now)
        #expect(try await store.entryCount() == 2)
        #expect(try await questions(store) == 1)

        // A guessed time an hour off is still a question, not a second purchase.
        let other = try await Self.store(.email)
        var guessed = try paste(text)
        guessed.eventAt = Fixture.date(16, 9)
        try await other.add(guessed, to: Self.axisCard.id, now: Fixture.now)
        try await other.ingest(Self.gmail(SyntheticMail.axisUsage.replacing("15-12-2026 13:05", with: "16-12-2026 10:30"), at: Fixture.date(16, 10, 31)), now: Fixture.now)
        #expect(try await questions(other) == 1)
    }

    @Test("The account chosen for a pasted message is remembered")
    func pastingAccount() async throws {
        let store = try await Self.store(.sms)
        let pasted = try paste(SyntheticSMS.axisDebitCard)
        #expect(try await store.preview(pasted, now: Fixture.now).accountID == nil)
        try await store.add(pasted, to: Self.axisBank.id, now: Fixture.now)
        let next = SyntheticSMS.axisDebitCard.replacing("BIG MARKET", with: "CITY BOOKS")
        #expect(try await store.preview(paste(next), now: Fixture.now).accountID == Self.axisBank.id)
        // The automation doesn't ask again either.
        #expect(try await store.ingest(Self.sms(next), now: Fixture.now) != .needsAccount)
    }

    @Test("Pasting a code or something unknown offers nothing to add")
    func pastingNothing() {
        #expect(BankPaste.read("123456 is your OTP for INR 425 at CAFE. Axis Bank") == .ignored(.oneTimePassword))
        #expect(BankPaste.read("Dinner at 8?") == .ignored(.unrelated))
        #expect(BankPaste.read("INR 700.00 was debited somehow. Axis Bank") == .ignored(.unreadable))
    }

    // MARK: - Cash

    @Test("Cash works with no source and with all of them, and is never merged with a bank payment")
    func cash() async throws {
        let bare = try LedgerStore.inMemory(now: Fixture.now)
        try await bare.add(paise: 425_00, merchant: "Cafe Mocha", account: Account.defaultCashID, at: Fixture.date(15, 13, 5))
        #expect(try await bare.spending().confirmed == .inr(paise: 425_00))

        for cashFirst in [true, false] {
            let store = try await Self.store(.wallet, .sms, .email, .mail)
            func addCash() async throws {
                try await store.add(paise: 425_00, merchant: "Cafe Mocha", account: Account.defaultCashID, at: Fixture.date(15, 13, 5))
            }
            if cashFirst { try await addCash() }
            try await store.ingest(Self.sms(SyntheticSMS.axisCard), now: Fixture.now)
            try await store.ingest(Self.gmail(SyntheticMail.axisUsage), now: Fixture.now)
            if !cashFirst { try await addCash() }
            #expect(try await store.entryCount() == 2)
            #expect(try await total(store) == 850_00)
            #expect(try await questions(store) == 0)
        }
    }

    // MARK: - Inbox

    @Test("Messages saved while the ledger is locked arrive once, whatever is interrupted", arguments: [SourceChannel.sms, .mail, .walletNotice, .bankNotice])
    func inbox(channel: SourceChannel) async throws {
        let folder = URL.temporaryDirectory.appending(path: "messages-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = MessageInbox(directory: folder, channel: channel)
        let first = switch channel {
        case .sms: try Self.delivery(BankDelivery.sms(SyntheticSMS.axisCard, sender: nil, receivedAt: Fixture.date(15, 13, 6)))
        case .mail: try Self.delivery(BankDelivery.mail(SyntheticMail.axisUsage, sender: "alerts@axisbank.com", subject: nil, receivedAt: Fixture.date(15, 13, 6)))
        default: try PaymentNoticeTests.notice(channel, at: Fixture.date(15, 13, 6))
        }
        #expect(throws: MessageInboxError.turnedOff) { try inbox.save(first) }
        try inbox.turnOn()
        try inbox.save(first)

        // Nothing on disk but parsed fields.
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            // As printed: a bare "88" can also turn up in the file's random ID.
            #expect(!text.contains("Avl") && !text.contains("Available") && !text.contains("88000.50") && !text.contains("88,000"))
        }

        let store = try await Self.store(channel)
        // Stopped between the ledger and the file, and then relaunched.
        try await store.record(#require(try inbox.waiting().first).delivery, from: channel, now: Fixture.now)
        let relaunched = MessageInbox(directory: folder, channel: channel)
        #expect(relaunched.isOn)
        async let one = store.importMessages(from: relaunched, now: Fixture.now)
        async let two = store.importMessages(from: relaunched, now: Fixture.now)
        _ = try await (one, two)
        #expect(try relaunched.waiting().isEmpty)
        #expect(try await store.entryCount() == 1)
        #expect(try await store.sourceSummary(channel)?.connection.lastSuccessAt == Fixture.date(15, 13, 6))

        // A file that lost its content still says a payment happened.
        try Data("?".utf8).write(to: folder.appending(path: "x.message"))
        try await store.importMessages(from: relaunched, now: Fixture.now)
        #expect(try await store.reviewItems().contains { if case .draft = $0 { true } else { false } })
    }

    @Test("The sample runs the whole way and leaves nothing", arguments: [SourceChannel.sms, .mail, .walletNotice, .bankNotice])
    func sample(channel: SourceChannel) async throws {
        let folder = URL.temporaryDirectory.appending(path: "sample-\(UUID().uuidString)", directoryHint: .isDirectory)
        let row = try #require(try await MessageSample.run(channel, in: folder, now: Fixture.now))
        #expect(row.entry.amount == .inr(paise: -425_00))
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test("Mail from the automation keeps the ledger out of backups, like Gmail")
    func backups() async throws {
        #expect(try await !Self.store(.sms).holdsMail())
        #expect(try await Self.store(.mail).holdsMail())
    }

    @Test("Real messages never enter the demo")
    func demo() async throws {
        let demo = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.connectMessages(.sms) }
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.add(paste(SyntheticSMS.axisCard), to: Account.defaultCashID) }
    }
}
