import Foundation
import Testing
@testable import DaijinCore

@Suite("Several witnesses of one purchase (synthetic samples only)")
struct WitnessTests {
    typealias Messages = MessageLedgerTests

    /// Pays with HSBC while Settings still says the Axis card is the Apple Pay one.
    static let hsbcCard = Account(id: .init("hsbcCard"), name: "HSBC card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.date(1, month: 11))

    private func store() async throws -> LedgerStore {
        let store = try await Messages.store(.wallet, .sms, .walletNotice, .bankNotice)
        try await store.saveAccount(Self.hsbcCard)
        return store
    }

    private func total(_ store: LedgerStore) async throws -> Int64 {
        let total = try await store.spending()
        return total.confirmed.minorUnits + total.awaiting.minorUnits
    }

    private func pairs(_ store: LedgerStore) async throws -> [ReviewItem.DuplicatePair] {
        try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }
    }

    private static func orders<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let item = rest.remove(at: index)
            return orders(rest).map { [item] + $0 }
        }
    }

    // MARK: - ₹1,425 at Third Wave Coffee, 11:20

    enum Report: String, CaseIterable, Sendable { case tap, notice, numberedNotice, bankNotice, sms, statement }

    private func send(_ report: Report, to store: LedgerStore) async throws {
        let moment = Fixture.date(15, 11, 21)
        switch report {
        case .tap:
            try await store.record(WalletTap(
                id: "t", amountText: "₹1,425.00", merchantText: "Third Wave Coffee", cardLabel: nil, time: nil, receivedAt: moment, accountID: Messages.axisCard.id
            ), now: Fixture.now)
        case .notice, .numberedNotice:
            try await store.record(notice(report == .notice ? "" : "\nHSBC •••• 9876", at: moment), from: .walletNotice, now: Fixture.now)
        case .bankNotice:
            let notice = PaymentNotice(title: "HSBC", body: SyntheticSMS.hsbcCard, receivedAt: moment)
            try await store.record(Messages.delivery(BankDelivery.notice(notice, from: .bankNotice)), from: .bankNotice, now: Fixture.now)
        case .sms:
            try await store.ingest(Messages.sms(SyntheticSMS.hsbcCard, at: moment), now: Fixture.now)
        case .statement:
            var statement = try StatementImportTests.card([("16/12/2026", "THIRD WAVE COFFEE BENGALURU", -1_425_00)])
            statement.layout = .hsbcCardPDF
            statement.digits = "9876"
            try await store.importStatement(statement, into: Self.hsbcCard.id, now: Fixture.now)
        }
    }

    private func notice(_ card: String, at moment: Date, shop: String = "Third Wave Coffee", amount: String = "₹1,425.00") throws -> BankDelivery {
        try Messages.delivery(BankDelivery.notice(PaymentNotice(title: shop, body: amount + card, receivedAt: moment), from: .walletNotice))
    }

    @Test("Whatever Wallet assumed, one purchase ends up once on the card that was named, in every order", arguments: [
        [Report.tap, .sms, .notice], [.tap, .numberedNotice], [.tap, .sms, .numberedNotice], [.tap, .notice, .bankNotice, .sms],
        [.tap, .bankNotice, .sms, .numberedNotice], [.notice, .sms], [.notice, .tap, .bankNotice],
    ])
    func wrongCard(reports: [Report]) async throws {
        for order in Self.orders(reports) {
            let store = try await store()
            for report in order { try await send(report, to: store) }
            let export = try await store.export()
            #expect(export.entries.map(\.accountID) == [Self.hsbcCard.id], "\(order)")
            #expect(export.observations.count == order.count && export.entries.first?.paymentMethod == .applePay, "\(order)")
            #expect(try await total(store) == 1_425_00, "\(order)")
            #expect(try await pairs(store).isEmpty, "\(order)")
        }
    }

    @Test("A bank's word about a statement row brings the tap along from the other card")
    func overStatement() async throws {
        for order in Self.orders([Report.tap, .sms, .statement]) {
            let store = try await store()
            for report in order { try await send(report, to: store) }
            let entries = try await store.export().entries
            #expect(entries.map(\.accountID) == [Self.hsbcCard.id], "\(order)")
            #expect(entries.first?.paymentMethod == .applePay && entries.first?.merchantName == "Third Wave Coffee", "\(order)")
            #expect(try await pairs(store).isEmpty, "\(order)")
            #expect(try await total(store) == 1_425_00, "\(order)")
        }
    }

    @Test("What the user changed on the tap is asked about, not folded in silently")
    func editedTap() async throws {
        let store = try await store()
        try await send(.statement, to: store)
        try await send(.tap, to: store)
        let tap = try #require(try await store.export().entries.first { $0.accountID == Messages.axisCard.id })
        _ = try await store.categorize(tap.id, as: SpendingCategory.groceries, scope: .justThisOne, now: Fixture.now)
        // Each further report repeats the question to no one, and none is lost.
        try await send(.sms, to: store)
        try await send(.bankNotice, to: store)
        #expect(try await pairs(store).count == 1)
        let pair = try #require(try await pairs(store).first)
        let merged = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        #expect(try await store.entry(merged.entryID).accountID == Self.hsbcCard.id)
        #expect(try await store.entryCount() == 1)
        #expect(try await total(store) == 1_425_00)
    }

    @Test("Two purchases the user keeps apart stay apart when the bank reports again")
    func keptApart() async throws {
        let store = try await store()
        try await send(.statement, to: store)
        try await send(.tap, to: store)
        let tap = try #require(try await store.export().entries.first { $0.accountID == Messages.axisCard.id })
        _ = try await store.confirm(tap.id, now: Fixture.now)
        try await send(.sms, to: store)
        _ = try await store.keepBoth(#require(try await pairs(store).first).link.id)
        try await send(.bankNotice, to: store)
        #expect(try await pairs(store).isEmpty)
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 2 * 1_425_00)
    }

    @Test("A note on the tap goes with it")
    func note() async throws {
        let store = try await store()
        try await send(.statement, to: store)
        try await send(.tap, to: store)
        let id = try #require(try await store.export().entries.first { $0.accountID == Messages.axisCard.id }).id
        try await store.writer.write { db in try db.execute(sql: "UPDATE ledgerEntry SET note = 'With Anu' WHERE id = ?", arguments: [id]) }
        try await send(.sms, to: store)
        #expect(try await store.export().entries.map(\.note) == ["With Anu"])
    }

    @Test("What the user typed is asked about once in every order, on either card", arguments: [true, false])
    func typed(onBanksCard: Bool) async throws {
        for order in Self.orders([Report.tap, .sms]) {
            let store = try await store()
            let account = onBanksCard ? Self.hsbcCard.id : Messages.axisCard.id
            try await store.add(paise: 1_425_00, merchant: "Coffee", account: account, at: Fixture.date(15, 11))
            for report in order { try await send(report, to: store) }
            #expect(try await store.entryCount() == 2, "\(order)")
            let asked = try await pairs(store)
            #expect(asked.count == 1, "\(order)")
            _ = try await store.mergeDuplicate(#require(asked.first).link.id, now: Fixture.now)
            #expect(try await store.export().entries.map(\.accountID) == [Self.hsbcCard.id], "\(order)")
            #expect(try await total(store) == 1_425_00, "\(order)")
        }
    }

    @Test("A card the user picked for an unclear notification stays the card", arguments: [true, false])
    func pickedCard(bankFirst: Bool) async throws {
        let store = try await Messages.store(.sms, .walletNotice)
        try await store.saveAccount(Self.hsbcCard)
        let unclear = PaymentNotice(title: "Third Wave Coffee", body: "Transaction", receivedAt: Fixture.date(15, 11, 21))
        try await store.record(Messages.delivery(BankDelivery.notice(unclear, from: .walletNotice)), from: .walletNotice, now: Fixture.now)
        guard case .draft(let draft)? = try await store.reviewItems().first else { Issue.record(); return }
        if bankFirst { try await send(.sms, to: store) }
        try await store.complete(draft, amount: .inr(paise: 1_425_00), merchant: "Third Wave Coffee", accountID: Messages.axisCard.id, now: Fixture.now)
        if !bankFirst { try await send(.sms, to: store) }
        #expect(Set(try await store.export().entries.map(\.accountID)) == [Messages.axisCard.id, Self.hsbcCard.id])
        #expect(try await total(store) == 2 * 1_425_00)
    }

    @Test("A bill split over two cards stays two when Wallet names one and the bank the other", arguments: [true, false])
    func splitBill(noticeFirst: Bool) async throws {
        let store = try await store()
        let axis = try notice("\nAxis Bank •••• 4321", at: Fixture.date(15, 11, 21))
        if noticeFirst { try await store.record(axis, from: .walletNotice, now: Fixture.now) }
        try await send(.sms, to: store)
        if !noticeFirst { try await store.record(axis, from: .walletNotice, now: Fixture.now) }
        #expect(Set(try await store.export().entries.map(\.accountID)) == [Messages.axisCard.id, Self.hsbcCard.id])
        #expect(try await total(store) == 2 * 1_425_00)
    }

    @Test("A weak likeness on one card doesn't hide the purchase on the other")
    func weakLikeness() async throws {
        let store = try await store()
        // Another ₹1,425 on the Axis card, somewhere else and half an hour before.
        try await store.ingest(Messages.sms("Spent INR 1425\nAxis Bank Card no. XX4321\n15-12-26 10:50:00 IST\nCROMA RETAIL\nAvl Limit: INR 88000", at: Fixture.date(15, 10, 50)), now: Fixture.now)
        try await send(.sms, to: store)
        try await send(.tap, to: store)
        #expect(try await store.entryCount() == 2)
        #expect(try await pairs(store).isEmpty)
        #expect(try await total(store) == 2 * 1_425_00)
    }

    @Test("A decline on the card that was used asks about the tap on the other", arguments: [true, false])
    func declinedElsewhere(tapFirst: Bool) async throws {
        let store = try await store()
        let decline = try Messages.sms("HSBC: Transaction for INR 1,425.00 at THIRD WAVE COFFEE on your HSBC Credit Card ending with 9876 was declined on 15-12-26 at 11:20.", at: Fixture.date(15, 11, 21))
        #expect(decline.status == .failed)
        if tapFirst { try await send(.tap, to: store) }
        try await store.ingest(decline, now: Fixture.now)
        if !tapFirst { try await send(.tap, to: store) }
        // A tap that comes after a decline is usually the retry on another card.
        guard tapFirst else {
            #expect(try await pairs(store).isEmpty)
            #expect(try await total(store) == 1_425_00)
            return
        }
        let pair = try #require(try await pairs(store).first)
        _ = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        #expect(try await store.entryCount() == 1)
        #expect(try await total(store) == 0)
    }

    // MARK: - Two quick purchases

    @Test("Two quick purchases stay two, however many sources report each", arguments: [0, 1, 2, 3, 4, 5])
    func quickTwins(seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        let store = try await store()
        // An iPhone that was off hands over everything at once: taps, then texts.
        for id in ["a", "b"] {
            try await store.record(WalletTap(
                id: id, amountText: "₹100.00", merchantText: "Cafe Mocha", cardLabel: nil, time: nil,
                receivedAt: Fixture.date(15, 13, id == "a" ? 0 : 4), accountID: Messages.axisCard.id
            ), now: Fixture.now)
        }
        var rest: [(SourceChannel, BankDelivery)] = []
        for minute in [0, 4] {
            let text = "Spent INR 100\nAxis Bank Card no. XX4321\n15-12-26 13:0\(minute):30 IST\nCAFE MOCHA\nAvl Limit: INR 88000"
            rest.append((.sms, try Messages.delivery(BankDelivery.sms(text, sender: nil, receivedAt: Fixture.date(15, 13, minute + 1)))))
            rest.append((.walletNotice, try notice("", at: Fixture.date(15, 13, minute), shop: "Cafe Mocha", amount: "₹100.00")))
        }
        for (channel, delivery) in rest.shuffled(using: &random) { try await store.record(delivery, from: channel, now: Fixture.now) }
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 200_00)
        for entry in try await store.export().entries {
            let sources = try await store.export().observations.filter { $0.entryID == entry.id }.map(\.source)
            #expect(sources.count == 3 && Set(sources).count == 3)
        }
    }

    @Test("Bank times twelve minutes apart are never one purchase without asking")
    func printedTimes() async throws {
        let store = try await Messages.store(.sms, .bankNotice)
        func text(_ time: String) -> String { "Spent INR 100\nAxis Bank Card no. XX4321\n15-12-26 \(time) IST\nCAFE MOCHA\nAvl Limit: INR 88000" }
        try await store.ingest(Messages.sms(text("13:00:22"), at: Fixture.date(15, 13, 1)), now: Fixture.now)
        let later = PaymentNotice(title: "Axis Bank", body: text("13:12:40"), receivedAt: Fixture.date(15, 13, 13))
        try await store.record(Messages.delivery(BankDelivery.notice(later, from: .bankNotice)), from: .bankNotice, now: Fixture.now)
        #expect(try await store.entryCount() == 2)
        #expect(try await total(store) == 200_00)
        #expect(try await pairs(store).count == 1)

        // Nor are they listed as one while their account is unknown.
        let first = try Messages.sms(text("13:00:22")), second = try Messages.delivery(BankDelivery.notice(later, from: .bankNotice)).payment
        #expect(try !LedgerStore.isSamePayment(first, #require(second)))
    }

    // MARK: - The same answer in every order

    @Test("A payment one source can't name is a purchase once another can, in both orders", arguments: [true, false])
    func kind(unnamedFirst: Bool) async throws {
        let store = try await Messages.store(.sms, .email)
        var unnamed = MatchingTests.candidate("1", source: .sms, reference: "R1", account: Messages.axisBank.id)
        unnamed.kind = .unresolved
        let named = MatchingTests.candidate("2", reference: "R1", account: Messages.axisBank.id)
        for item in unnamedFirst ? [unnamed, named] : [named, unnamed] { try await store.ingest(item, now: Fixture.now) }
        let entry = try #require(try await store.export().entries.first)
        let expected = try await reference(named)
        #expect(entry.kind == .purchase && entry.categorySource == expected.categorySource)
        #expect(try await total(store) == 425_00)
    }

    private func reference(_ candidate: ObservationCandidate) async throws -> LedgerEntry {
        let store = try await Messages.store(.email)
        try await store.ingest(candidate, now: Fixture.now)
        return try #require(try await store.export().entries.first)
    }

    @Test("What the user decided a payment was outlives later evidence")
    func keptKind() async throws {
        let store = try await Messages.store(.sms, .email)
        var unnamed = MatchingTests.candidate("1", source: .sms, reference: "R1", account: Messages.axisBank.id)
        unnamed.kind = .unresolved
        let id = try #require(try await store.ingest(unnamed, now: Fixture.now).entryID)
        _ = try await store.markAsOwnTransfer(id, now: Fixture.now)
        try await store.ingest(MatchingTests.candidate("2", reference: "R1", account: Messages.axisBank.id), now: Fixture.now)
        #expect(try await store.entry(id).kind == .ownTransfer)
    }

    // MARK: - One source never changes another

    @Test("Turning Apple Pay off leaves Wallet notifications on the card they were on")
    func withoutTaps() async throws {
        let store = try await store()
        try await store.connectWallet(to: Self.hsbcCard.id, now: Fixture.now)
        try await store.disconnectSource(.wallet, removingEvidence: true, now: Fixture.now)
        let shown = try #require(try await store.record(notice("", at: Fixture.date(15, 11, 21)), from: .walletNotice, now: Fixture.now).entryID)
        #expect(try await store.entry(shown).accountID == Self.hsbcCard.id)

        // A card that was put away is no answer.
        let archived = try await self.store()
        try await archived.writer.write { db in try db.execute(sql: "UPDATE account SET isArchived = 1 WHERE id = ?", arguments: [Messages.axisCard.id]) }
        try await archived.disconnectSource(.wallet, removingEvidence: false, now: Fixture.now)
        #expect(try await archived.record(notice("", at: Fixture.date(15, 11, 21)), from: .walletNotice, now: Fixture.now) == .needsAccount)

        // Choosing another card later is the newer answer.
        try await store.connectWallet(to: Messages.axisCard.id, now: Fixture.now)
        let next = try #require(try await store.record(notice("", at: Fixture.date(16, 11, 21)), from: .walletNotice, now: Fixture.now).entryID)
        #expect(try await store.entry(next).accountID == Messages.axisCard.id)
    }

    @Test("An amount typed for a draft that joins a bank's report doesn't lock the bank's amount")
    func draftAmount() async throws {
        let store = try await Messages.store(.sms, .walletNotice)
        for bankFirst in [true, false] {
            let day = bankFirst ? 15 : 17
            let unclear = try Messages.delivery(BankDelivery.notice(PaymentNotice(title: "Cafe Mocha", body: "Transaction", receivedAt: Fixture.date(day, 13, 5)), from: .walletNotice))
            try await store.record(unclear, from: .walletNotice, now: Fixture.now)
            guard case .draft(let draft)? = try await store.reviewItems().first(where: { if case .draft = $0 { true } else { false } }) else { Issue.record(); return }
            let bank = try Messages.sms(SyntheticSMS.axisCard.replacingOccurrences(of: "15-12-26", with: "\(day)-12-26"), at: Fixture.date(day, 13, 6))
            if bankFirst { try await store.ingest(bank, now: Fixture.now) }
            let id = try #require(try await store.complete(draft, amount: .inr(paise: 425_00), merchant: "Cafe Mocha", accountID: Messages.axisCard.id, now: Fixture.now).entryID)
            let isLocked = try await store.writer.read { db in try LedgerStore.overrides(db, for: id).contains(.amount) }
            #expect(isLocked == !bankFirst)
        }
    }

    // MARK: - Names that sound like adverts

    @Test("A card or shop that sounds like an offer never makes a payment vanish")
    func offerNames() throws {
        func read(_ title: String, _ body: String) -> AlertReading {
            WalletNoticeReader().read(PaymentNotice(title: title, body: body, receivedAt: Fixture.now))
        }
        guard case .payment(let payment) = read("Zomato", "₹425.00\nAxis Bank Rewards Credit Card •••• 4321") else { Issue.record(); return }
        #expect(payment.amount == .inr(paise: -425_00) && payment.merchantText == "Zomato" && payment.accountHint?.digits == "4321")
        // Where the name could as well be an advert, the user is asked.
        #expect(read("Discount Pharmacy", "₹425.00") == .ignored(.unreadable))
        #expect(read("Flat 20% off", "₹425.00 at Zomato") == .ignored(.unreadable))
        #expect(read("Wallet", "₹100 off on orders over ₹499") == .ignored(.notAPayment))
    }

    @Test("A footer about EMI doesn't hide that a card was used")
    func usedCard() {
        func read(_ text: String) -> AlertReading { BankMessageReader().read(BankMessage(text: text, sender: nil, receivedAt: Fixture.now)) }
        #expect(read("Axis Bank Card XX4321 used at CAFE. INR 425.00. Convert to EMI now.") == .ignored(.unreadable))
        #expect(read("Axis Bank: get 10% off when Card XX4321 is used at CAFE for INR 425.00. T&C apply.") == .ignored(.notAPayment))
        #expect(read("Axis Bank: Get INR 500 off on your next purchase at CROMA with your Credit Card ending with 4321. T&C apply.") == .ignored(.notAPayment))
        #expect(read("Axis Bank: convert your purchase of INR 5,000.00 on Card XX4321 to EMI now.") == .ignored(.notAPayment))
    }
}
