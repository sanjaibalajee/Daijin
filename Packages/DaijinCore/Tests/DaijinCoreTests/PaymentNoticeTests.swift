import Foundation
import Testing
@testable import DaijinCore

@Suite("Payment notifications (synthetic samples only)")
struct PaymentNoticeTests {
    typealias Messages = MessageLedgerTests

    static func notice(_ channel: SourceChannel, at received: Date) throws -> BankDelivery {
        try Messages.delivery(BankDelivery.notice(channel == .walletNotice
            ? PaymentNotice(title: "Cafe Mocha", body: "₹425.00\nAxis Bank •••• 4321", receivedAt: received)
            : PaymentNotice(title: "Axis Bank", body: SyntheticSMS.axisCard, receivedAt: received), from: channel))
    }

    private func read(_ title: String?, _ body: String?) -> AlertReading { read(title, nil, body) }

    private func read(_ title: String?, _ subtitle: String?, _ body: String?) -> AlertReading {
        WalletNoticeReader().read(PaymentNotice(title: title, subtitle: subtitle, body: body, receivedAt: Fixture.now))
    }

    private func total(_ store: LedgerStore) async throws -> Int64 {
        let total = try await store.spending()
        return total.confirmed.minorUnits + total.awaiting.minorUnits
    }

    private func questions(_ store: LedgerStore) async throws -> Int {
        try await store.reviewItems().count { if case .possibleDuplicate = $0 { true } else { false } }
    }

    // MARK: - Reading Wallet

    @Test("An amount by itself or in a plain sentence is read, wherever its parts are", arguments: [
        ["Zomato", "", "₹425.00"],
        ["Zomato", "Axis Bank •••• 4321", "₹425.00"],
        ["Axis Bank •••• 4321", "Zomato", "₹ 425"],
        ["Wallet", "", "Zomato\n₹425.00"],
        ["", "", "₹425.00 at Zomato"],
        ["Apple Pay", "", "You paid ₹425.00 to Zomato with Axis Bank Visa •••• 4321."],
        ["Axis Bank Credit Card", "Purchase", "Zomato, ₹425.00"],
        ["Zomato", "", "₹425.00 · Axis Bank •••• 4321 · Now"],
        ["Zomato", "", "Zomato\n₹425.00"],
        ["Transaction", "", "Purchase of INR 425.00 at Zomato"],
    ])
    func amounts(parts: [String]) throws {
        guard case .payment(let candidate) = read(parts[0], parts[1], parts[2]) else { Issue.record("\(parts)"); return }
        #expect(candidate.amount == .inr(paise: -425_00) && candidate.merchantText == "Zomato", "\(parts) \(candidate.merchantText)")
        #expect(candidate.paymentMethod == .applePay && candidate.kind == .purchase && candidate.status == .provisional)
        // Nothing is trusted before a real one was seen, and arriving isn't paying.
        #expect(candidate.needsCheck && !candidate.isEventTimeExact)
        if parts.contains(where: { $0.contains("4321") }) {
            #expect(candidate.accountHint == AccountHint(issuer: .axis, instrument: .card, digits: "4321"))
        }
    }

    @Test("A refund comes back and a decline takes nothing")
    func otherMeanings() throws {
        for text in ["Refund of ₹100.00 from Zomato", "₹100.00 refunded by Zomato", "Refund\nZomato\n₹100.00", "Zomato\n+₹100.00"] {
            guard case .payment(let refund) = read(nil, text) else { Issue.record("\(text)"); continue }
            #expect(refund.kind == .refund && refund.amount == .inr(paise: 100_00) && refund.merchantText == "Zomato", "\(text)")
        }
        guard case .payment(let declined) = read("Zomato", "Declined", "₹425.00") else { Issue.record(); return }
        #expect(declined.status == .failed)
        #expect(read("Axis Bank •••• 4321", "Payment declined") == .ignored(.decline))
    }

    @Test("Codes, offers, reminders and notices about cards leave nothing", arguments: [
        "123456 is your OTP for ₹425.00 at Zomato", "Spend ₹500 and get ₹50 back", "Get 5% cashback up to ₹100 with Apple Pay",
        "Your card is ready for Apple Pay", "Boarding starts at 18:20", "₹649.00 will be debited on 20 Dec for Netflix",
        "₹100 off on orders over ₹499",
    ])
    func nothing(text: String) {
        guard case .drop = BankDelivery.notice(PaymentNotice(title: "Wallet", body: text, receivedAt: Fixture.now), from: .walletNotice)
        else { Issue.record("\(text)"); return }
    }

    @Test("What says it was a payment but not clearly how much is never guessed", arguments: [
        "Transaction at Zomato", "Zomato ₹425.00 ₹40.00 tip", "Zomato\n₹425.00\n₹40.00", "₹425.00 of your ₹900.00 purchase at Zomato",
        "Zomato will be refunded ₹100.00 within 5 days",
    ])
    func unclear(text: String) {
        #expect(read("Wallet", text) == .ignored(.unreadable), "\(text)")
    }

    @Test("A price in another currency waits for its rupees")
    func foreign() {
        guard case .payment(let candidate) = WalletNoticeReader(isProven: true).read(PaymentNotice(title: "Netflix", body: "USD 5.00", receivedAt: Fixture.now))
        else { Issue.record(); return }
        #expect(candidate.amount.currencyCode == "USD" && candidate.needsCheck)
    }

    // MARK: - Reading a bank's app

    @Test("A bank's app is read like its SMS, and others are refused")
    func bankApp() throws {
        let received = Fixture.date(15, 13, 6)
        func read(_ notice: PaymentNotice) -> BankDelivery.Reading { BankDelivery.notice(notice, from: .bankNotice) }
        let whole = try Messages.delivery(read(PaymentNotice(body: "Axis Bank\n" + SyntheticSMS.axisCard, receivedAt: received)))
        let parts = try Messages.delivery(read(PaymentNotice(title: "Axis Bank", body: SyntheticSMS.axisCard, app: "Axis Mobile", receivedAt: received)))
        #expect(whole.payment?.amount == .inr(paise: -425_00) && parts.payment?.amount == whole.payment?.amount)
        #expect(parts.payment?.merchantText == "CAFE MOCHA" && parts.payment?.needsCheck == true)
        // The app's name is enough when the text doesn't name the bank.
        let unnamed = PaymentNotice(title: "Card used", body: "INR 425.00 spent on Credit Card XX4321 at CAFE MOCHA on 15-12-26", app: "Axis Mobile", receivedAt: received)
        #expect(try Messages.delivery(read(unnamed)).payment?.accountHint?.issuer == .axis)

        for notice in [
            PaymentNotice(title: "Zomato", body: "Your order for ₹425.00 is on its way", app: "Zomato", receivedAt: received),
            PaymentNotice(title: "+91 98765 43210", body: SyntheticSMS.axisCard, app: "Messages", receivedAt: received),
            PaymentNotice(title: "AX-AXISBK-P", body: "INR 425.00 spent on Axis Bank Card XX4321 at CAFE", app: "Messages", receivedAt: received),
            PaymentNotice(title: "Axis Bank", body: "123456 is your OTP for INR 425.00 at CAFE MOCHA", receivedAt: received),
        ] {
            guard case .drop = read(notice) else { Issue.record(); continue }
        }
    }

    // MARK: - Counting once

    /// One ₹425 purchase, as every source that could notice it tells it.
    enum Witness: String, CaseIterable, Sendable { case tap, wallet, bankApp, sms, gmail, mail, paste, statement }

    private struct Reports {
        var tap: WalletTap
        var deliveries: [Witness: BankDelivery]
        var gmail: ObservationCandidate
        var paste: ObservationCandidate
        var statement: StatementReadout

        init(untimed: Bool = false) throws {
            let sms = untimed ? "INR 425.00 spent on Axis Bank Credit Card XX4321 at CAFE MOCHA BENGALURU on 15-12-26." : SyntheticSMS.axisCard
            tap = WalletTap(
                id: "tap", amountText: "₹425.00", merchantText: "Cafe Mocha", cardLabel: nil, time: nil,
                receivedAt: Fixture.date(15, 13, 5), accountID: Messages.axisCard.id
            )
            let arrived = Fixture.date(15, 13, 6)
            deliveries = [
                .wallet: try notice(.walletNotice, at: Fixture.date(15, 13, 5)),
                .bankApp: try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Axis Bank", body: sms, receivedAt: arrived), from: .bankNotice)),
                .sms: try Messages.delivery(BankDelivery.sms(sms, sender: nil, receivedAt: arrived)),
                .mail: try Messages.delivery(BankDelivery.mail(SyntheticMail.axisUsage, sender: "alerts@axisbank.com", subject: nil, receivedAt: Fixture.date(15, 17))),
            ]
            gmail = try Messages.gmail(SyntheticMail.axisUsage)
            guard case .payment(let pasted) = BankPaste.read(SyntheticSMS.axisCard, now: Fixture.now) else { throw MessageInboxError.notSaved }
            paste = pasted
            statement = try StatementImportTests.card([("15/12/2026", "CAFE MOCHA BENGALURU", -425_00)])
        }

        func send(_ witness: Witness, to store: LedgerStore) async throws {
            switch witness {
            case .tap: try await store.record(tap, now: Fixture.now)
            case .wallet: try await store.record(deliveries[.wallet]!, from: .walletNotice, now: Fixture.now)
            case .bankApp: try await store.record(deliveries[.bankApp]!, from: .bankNotice, now: Fixture.now)
            case .sms: try await store.record(deliveries[.sms]!, from: .sms, now: Fixture.now)
            case .mail: try await store.record(deliveries[.mail]!, from: .mail, now: Fixture.now)
            case .gmail: try await store.ingest(gmail, now: Fixture.now)
            case .paste: try await store.add(paste, to: Messages.axisCard.id, now: Fixture.now)
            case .statement: try await store.importStatement(statement, into: Messages.axisCard.id, now: Fixture.now)
            }
        }
    }

    private static func orders<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let item = rest.remove(at: index)
            return orders(rest).map { [item] + $0 }
        }
    }

    private func expectOne(_ order: [Witness], _ reports: Reports) async throws {
        let store = try await Messages.store(.wallet, .sms, .email, .mail, .walletNotice, .bankNotice)
        for witness in order { try await reports.send(witness, to: store) }
        let export = try await store.export()
        #expect(export.entries.count == 1 && export.observations.count == order.count, "\(order)")
        #expect(try await total(store) == 425_00, "\(order)")
        #expect(try await questions(store) == 0, "\(order)")
        #expect(export.entries.first?.paymentMethod == .applePay || !order.contains { [.tap, .wallet].contains($0) }, "\(order)")
        #expect(export.entries.first?.accountID == Messages.axisCard.id, "\(order)")
    }

    @Test("Tap, both notifications, SMS and email are one purchase in all 120 orders", arguments: [true, false])
    func everyOrder(untimed: Bool) async throws {
        let reports = try Reports(untimed: untimed)
        for order in Self.orders([Witness.tap, .wallet, .bankApp, .sms, .gmail]) { try await expectOne(order, reports) }
    }

    @Test("Every mix of all eight ways to notice a purchase is still one purchase")
    func everyMix() async throws {
        let reports = try Reports()
        var random = SeededGenerator(seed: 27)
        for mask in 1..<(1 << Witness.allCases.count) {
            let mix = Witness.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            try await expectOne(mix.shuffled(using: &random), reports)
        }
    }

    @Test("A purchase in an app has no tap, and its notification and SMS are one payment")
    func inApp() async throws {
        for noticeFirst in [true, false] {
            let store = try await Messages.store(.sms, .walletNotice)
            let notice = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Zomato", body: "₹612.50 · Axis Bank •••• 4321", receivedAt: Fixture.date(15, 20, 1)), from: .walletNotice))
            let sms = try Messages.sms("Spent INR 612.5\nAxis Bank Card no. XX4321\n15-12-26 20:00:41 IST\nZOMATO LIMITED\nAvl Limit: INR 88000", at: Fixture.date(15, 20, 2))
            if noticeFirst { try await store.record(notice, from: .walletNotice, now: Fixture.now) }
            try await store.ingest(sms, now: Fixture.now)
            if !noticeFirst { try await store.record(notice, from: .walletNotice, now: Fixture.now) }
            let entry = try #require(try await store.export().entries.first)
            #expect(try await store.entryCount() == 1)
            #expect(entry.merchantName == "Zomato" && entry.paymentMethod == .applePay)
            // The user agrees once, and that is all.
            _ = try await store.acceptAlerts([entry.id], now: Fixture.now)
            #expect(try await store.spending().confirmed == .inr(paise: 612_50))
        }
    }

    @Test("Two real purchases of the same amount stay two, seen by any mix of sources")
    func twoMeals() async throws {
        func meal(_ hour: Int) throws -> [(SourceChannel, BankDelivery)] {
            let received = Fixture.date(15, hour, 1)
            let sms = "Spent INR 100\nAxis Bank Card no. XX4321\n15-12-26 \(String(format: "%02d", hour)):00:30 IST\nCAFE MOCHA\nAvl Limit: INR 88000"
            return [
                (.walletNotice, try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Cafe Mocha", body: "₹100.00", receivedAt: received), from: .walletNotice))),
                (.bankNotice, try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Axis Bank", body: sms, receivedAt: received), from: .bankNotice))),
                (.sms, try Messages.delivery(BankDelivery.sms(sms, sender: nil, receivedAt: received))),
            ]
        }
        let lunch = try meal(9), dinner = try meal(15)
        for first in lunch {
            for second in dinner {
                let store = try await Messages.store(.wallet, .sms, .walletNotice, .bankNotice)
                for (channel, delivery) in [first, second] { try await store.record(delivery, from: channel, now: Fixture.now) }
                #expect(try await store.entryCount() == 2, "\(first.0) \(second.0)")
            }
        }
        var random = SeededGenerator(seed: 6)
        for round in 0..<60 {
            let store = try await Messages.store(.wallet, .sms, .walletNotice, .bankNotice)
            let isInTurn = round < 30
            let order = isInTurn
                ? lunch.shuffled(using: &random) + dinner.shuffled(using: &random)
                : (lunch + dinner).shuffled(using: &random)
            for (channel, delivery) in order { try await store.record(delivery, from: channel, now: Fixture.now) }
            #expect(try await total(store) == 200_00, "\(order.map(\.0))")
            // Reports that overtake each other by hours may need a word from the user.
            #expect(try await questions(store) <= (isInTurn ? 0 : 1), "\(order.map(\.0))")
        }
    }

    @Test("The same notification twice is a question, never a silent second purchase")
    func replay() async throws {
        let store = try await Messages.store(.wallet, .walletNotice)
        for minute in [5, 6] { try await store.record(Self.notice(.walletNotice, at: Fixture.date(15, 13, minute)), from: .walletNotice, now: Fixture.now) }
        #expect(try await questions(store) == 1)
    }

    @Test("The bank declining it settles what Wallet showed, in both orders")
    func declined() async throws {
        let decline = try Messages.delivery(BankDelivery.sms(
            "Transaction of INR 425.00 at CAFE MOCHA on Axis Bank Credit Card XX4321 declined on 15-12-26 13:05:10.", sender: nil, receivedAt: Fixture.date(15, 13, 6)
        ))
        for declineFirst in [true, false] {
            let store = try await Messages.store(.sms, .walletNotice)
            let shown = try Self.notice(.walletNotice, at: Fixture.date(15, 13, 5))
            if declineFirst { try await store.record(decline, from: .sms, now: Fixture.now) }
            try await store.record(shown, from: .walletNotice, now: Fixture.now)
            if !declineFirst { try await store.record(decline, from: .sms, now: Fixture.now) }
            #expect(try await store.entryCount() == 1)
            #expect(try await total(store) == 0, "\(declineFirst)")
        }
    }

    // MARK: - Names and cards

    @Test("A company behind a shop is asked about once, and then known in both orders")
    func aliases() async throws {
        func zepto(_ day: Int) throws -> (BankDelivery, BankDelivery) {
            (try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Zepto", body: "₹299.00 · Axis Bank •••• 4321", receivedAt: Fixture.date(day, 9, 1)), from: .walletNotice)),
             try Messages.delivery(BankDelivery.sms("Spent INR 299\nAxis Bank Card no. XX4321\n\(day)-12-26 09:00:30 IST\nORCHID TECHNOLOGIES\nAvl Limit: INR 88000", sender: nil, receivedAt: Fixture.date(day, 9, 1))))
        }
        let store = try await Messages.store(.sms, .walletNotice)
        let first = try zepto(8)
        try await store.record(first.0, from: .walletNotice, now: Fixture.now)
        try await store.record(first.1, from: .sms, now: Fixture.now)
        #expect(try await questions(store) == 1)
        for case .possibleDuplicate(let pair) in try await store.reviewItems() { _ = try await store.mergeDuplicate(pair.link.id, now: Fixture.now) }
        #expect(try await store.entryCount() == 1)

        let second = try zepto(10), third = try zepto(12)
        try await store.record(second.0, from: .walletNotice, now: Fixture.now)
        try await store.record(second.1, from: .sms, now: Fixture.now)
        try await store.record(third.1, from: .sms, now: Fixture.now)
        try await store.record(third.0, from: .walletNotice, now: Fixture.now)
        #expect(try await store.entryCount() == 3)
        #expect(try await questions(store) == 0)
        #expect(try await total(store) == 3 * 299_00)
    }

    @Test("A company Daijin knows owns the shop needs no question", arguments: [true, false])
    func knownOwner(tapFirst: Bool) async throws {
        let store = try await Messages.store(.sms, .walletNotice)
        let tap = try Messages.delivery(BankDelivery.notice(
            PaymentNotice(title: "Zomato", body: "₹299.00 · Axis Bank •••• 4321", receivedAt: Fixture.date(8, 9, 1)), from: .walletNotice
        ))
        let alert = try Messages.delivery(BankDelivery.sms(
            "Spent INR 299\nAxis Bank Card no. XX4321\n08-12-26 09:00:30 IST\nETERNAL LIMITED\nAvl Limit: INR 88000", sender: nil, receivedAt: Fixture.date(8, 9, 1)
        ))
        if tapFirst { try await store.record(tap, from: .walletNotice, now: Fixture.now) }
        try await store.record(alert, from: .sms, now: Fixture.now)
        if !tapFirst { try await store.record(tap, from: .walletNotice, now: Fixture.now) }
        #expect(try await store.entryCount() == 1)
        #expect(try await questions(store) == 0)
        #expect(try await total(store) == 299_00)
    }

    @Test("A tap filed under the wrong card moves to the one the bank names", arguments: [true, false])
    func wrongCard(tapFirst: Bool) async throws {
        let store = try await Messages.store(.wallet, .sms)
        let other = Account(id: .init("hsbcCard"), name: "HSBC card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.date(1, month: 11))
        try await store.saveAccount(other)
        let tap = WalletTap(id: "t", amountText: "₹1,425.00", merchantText: "Third Wave Coffee", cardLabel: "HSBC", time: nil, receivedAt: Fixture.date(15, 11, 21), accountID: Messages.axisCard.id)
        let sms = try Messages.sms(SyntheticSMS.hsbcCard, at: Fixture.date(15, 11, 21))
        if tapFirst { try await store.record(tap, now: Fixture.now) }
        try await store.ingest(sms, now: Fixture.now)
        if !tapFirst { try await store.record(tap, now: Fixture.now) }
        let entries = try await store.export().entries
        #expect(entries.map(\.accountID) == [other.id])
        #expect(entries.first?.paymentMethod == .applePay)
        #expect(try await total(store) == 1_425_00)
    }

    @Test("Two banks reporting equal amounts at once are two purchases")
    func splitBill() async throws {
        let store = try await Messages.store(.sms)
        try await store.saveAccount(Account(id: .init("hsbcCard"), name: "HSBC card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.date(1, month: 11)))
        try await store.ingest(Messages.sms(SyntheticSMS.hsbcCard, at: Fixture.date(15, 11, 21)), now: Fixture.now)
        let axis = "Spent INR 1425\nAxis Bank Card no. XX4321\n15-12-26 11:20:22 IST\nTHIRD WAVE COFFEE\nAvl Limit: INR 88000"
        try await store.ingest(Messages.sms(axis, at: Fixture.date(15, 11, 21)), now: Fixture.now)
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 2 * 1_425_00)
    }

    // MARK: - Accounts

    @Test("A notification without a number goes to the Apple Pay card, or asks once")
    func account() async throws {
        let plain = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Zomato", body: "₹425.00", receivedAt: Fixture.date(15, 13)), from: .walletNotice))
        let connected = try await Messages.store(.wallet, .walletNotice)
        let id = try #require(try await connected.record(plain, from: .walletNotice, now: Fixture.now).entryID)
        #expect(try await connected.entry(id).accountID == Messages.axisCard.id)
        // It names a bank that isn't the chosen card's.
        let hsbc = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Zepto", body: "₹99.00\nHSBC Credit Card", receivedAt: Fixture.date(15, 14)), from: .walletNotice))
        #expect(try await connected.record(hsbc, from: .walletNotice, now: Fixture.now) == .needsAccount)

        let store = try await Messages.store(.walletNotice)
        #expect(try await store.record(plain, from: .walletNotice, now: Fixture.now) == .needsAccount)
        guard case .unknownAccount(let group)? = try await store.reviewItems().first else { Issue.record(); return }
        try await store.bind(group.hint, in: group.sourceScope, of: group.source, to: Messages.axisCard.id, now: Fixture.now)
        let next = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Blinkit", body: "₹80.00", receivedAt: Fixture.date(15, 15)), from: .walletNotice))
        #expect(try await store.record(next, from: .walletNotice, now: Fixture.now) != .needsAccount)
        #expect(try await store.heldObservations().isEmpty)
    }

    @Test("An unclear notification waits for its amount and then joins the bank's report")
    func draft() async throws {
        let store = try await Messages.store(.sms, .walletNotice)
        let unclear = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Cafe Mocha", body: "Transaction", receivedAt: Fixture.date(15, 13, 5)), from: .walletNotice))
        #expect(try await store.record(unclear, from: .walletNotice, now: Fixture.now) == .needsAmount)
        try await store.ingest(Messages.sms(SyntheticSMS.axisCard), now: Fixture.now)
        guard case .draft(let draft)? = try await store.reviewItems().first else { Issue.record(); return }
        #expect(draft.isFromWallet)
        try await store.complete(draft, amount: .inr(paise: 425_00), merchant: "Cafe Mocha", accountID: Messages.axisCard.id, now: Fixture.now)
        #expect(try await store.entryCount() == 1)
        #expect(try await total(store) == 425_00)
    }

    @Test("Only a source's own silence is mentioned, by its own name")
    func gaps() async throws {
        let store = try await Messages.store(.walletNotice, .bankNotice)
        try await store.record(Self.notice(.bankNotice, at: Fixture.date(15, 13, 6)), from: .bankNotice, now: Fixture.now)
        let summary = try await store.sourceSummary(.bankNotice), quiet = try await store.sourceSummary(.walletNotice)
        #expect(summary?.sinceConnecting == 1 && quiet?.sinceConnecting == 0)
        #expect(Set(SourceChannel.allCases.map(\.name)).count == SourceChannel.allCases.count)
    }
}

/// Repeatable shuffles, so a failure can be run again.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
