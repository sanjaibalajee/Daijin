import Foundation
import Testing
@testable import DaijinCore

@Suite("Reading an Apple Pay tap")
struct WalletTapReadingTests {
    private func read(
        _ amount: String?, _ merchant: String? = "Cafe Mocha", card: String? = nil, at time: Date? = nil
    ) -> WalletTap {
        WalletTap(amountText: amount, merchantText: merchant, cardLabel: card, time: time, receivedAt: Fixture.date(15, 13))
    }

    @Test("Rupee amounts are exact", arguments: [
        ("₹425.00", 425_00), ("₹ 425", 425_00), ("INR 425.50", 425_50), ("Rs. 1,425", 1_425_00),
        ("₹1,23,456.78", 1_23_456_78), ("425.50 INR", 425_50), ("₹\u{00A0}99.05", 99_05), ("\u{200E}₹12.30\n", 12_30),
    ])
    func rupees(text: String, paise: Int) {
        #expect(read(text).amount == .inr(paise: Int64(paise)))
    }

    @Test("Anything unclear has no amount, never zero and never a guess", arguments: [
        nil, "", "  ", "0", "₹0.00", "425.00", "-₹425.00", "₹-425", "500 USD", "$20.00", "US$20", "₹4,25", "₹425.005",
        "₹425 of ₹500", "Cafe Mocha", "₹", "₹99999999999999999999", "₹12,00,00,00,000",
    ])
    func unclear(text: String?) {
        #expect(read(text).amount == nil)
    }

    @Test("Merchant, card label and time may each be missing")
    func missingFields() {
        let bare = read("₹425", nil)
        #expect(bare.merchantText.isEmpty && bare.eventAt == Fixture.date(15, 13) && bare.labelIssuer == nil)
        #expect(read("₹425", "  Blue \n Tokai\u{0000} 1234567890 ").merchantText == "Blue Tokai")
        #expect(read("₹425", String(repeating: "a", count: 500)).merchantText.count == 80)
    }

    @Test("A time is believed only when it is close to when the tap arrived")
    func time() {
        #expect(read("₹425", at: Fixture.date(15, 12, 58)).eventAt == Fixture.date(15, 12, 58))
        #expect(read("₹425", at: Fixture.date(16, 13)).eventAt == Fixture.date(15, 13))
        #expect(read("₹425", at: Fixture.date(1, 13)).eventAt == Fixture.date(15, 13))
    }

    @Test("What is kept holds no card label")
    func labelIsNotKept() throws {
        let tap = read("₹425", card: "HSBC Visa •••• 9876")
        #expect(tap.labelIssuer == .hsbc)
        #expect("HSBC Visa •••• 9876 \(UUID().uuidString)".showsNumber("9876"))
        let stored = String(decoding: try JSONEncoder().encode(tap), as: UTF8.self)
        #expect(!stored.showsNumber("9876") && !stored.contains("Visa"))
        #expect(!"\(tap)".contains("Mocha") && !"\(tap)".contains("425"))
    }
}

@Suite("Apple Pay taps in the ledger")
struct WalletLedgerTests {
    static func tap(
        _ id: String = UUID().uuidString,
        _ amount: String? = "₹425.00",
        _ merchant: String? = "Cafe Mocha",
        card: String? = nil,
        account: Account.ID? = Fixture.card.id,
        at date: Date = Fixture.date(15, 13)
    ) -> WalletTap {
        WalletTap(id: id, amountText: amount, merchantText: merchant, cardLabel: card, time: nil, receivedAt: date, accountID: account)
    }

    static func store() async throws -> LedgerStore {
        let store = try await LedgerStore.fixture()
        try await store.connectWallet(to: Fixture.card.id, now: Fixture.date(1))
        return store
    }

    private func duplicates(_ store: LedgerStore) async throws -> [ReviewItem.DuplicatePair] {
        try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }
    }

    private func drafts(_ store: LedgerStore) async throws -> [PaymentDraft] {
        try await store.reviewItems().compactMap { if case .draft(let draft) = $0 { draft } else { nil } }
    }

    // MARK: - One tap

    @Test("A tap alone is provisional and never confirmed spending")
    func provisional() async throws {
        let store = try await Self.store()
        guard case .created(let id) = try await store.record(Self.tap()) else { Issue.record(); return }
        let entry = try await store.entry(id)
        #expect(entry.lifecycle == .provisional && entry.paymentMethod == .applePay && entry.accountID == Fixture.card.id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 425_00)))
    }

    @Test("The chosen card pays, whatever the label says")
    func chosenCard() async throws {
        let store = try await Self.store()
        try await store.saveAccount(Account(
            id: .init("other"), name: "HSBC card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.now
        ))
        guard case .needsReview(let id) = try await store.record(Self.tap(card: "HSBC Visa 9876")) else { Issue.record(); return }
        #expect(try await store.entry(id).accountID == Fixture.card.id)
        // A label naming the chosen bank, or no bank, is no reason to ask.
        guard case .created = try await store.record(Self.tap(card: "Axis Visa 9876", at: Fixture.date(14))) else { Issue.record(); return }
        guard case .created = try await store.record(Self.tap(card: "Visa 9876", at: Fixture.date(13))) else { Issue.record(); return }
    }

    @Test("A tap without a clear amount is a draft, and counts nowhere until the user fills it in")
    func draft() async throws {
        let store = try await Self.store()
        let tap = Self.tap("d", nil)
        #expect(try await store.record(tap) == .needsAmount)
        #expect(try await store.record(tap) == .replay)
        #expect(try await store.entryCount() == 0)
        #expect(try await store.spending() == .zero)

        let draft = try #require(try await drafts(store).first)
        #expect(draft.merchantText == "Cafe Mocha" && draft.eventAt == Fixture.date(15, 13))
        await #expect(throws: LedgerError.amountMustBePositive) {
            try await store.complete(draft, amount: .zero, merchant: "Cafe Mocha", accountID: Fixture.card.id)
        }
        _ = try await store.complete(draft, amount: .inr(paise: 425_00), merchant: "Cafe Mocha", accountID: Fixture.card.id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 425_00)))
        #expect(try await drafts(store).isEmpty)
        #expect(try await store.record(tap) == .replay)
        #expect(try await store.entryCount() == 1)
    }

    @Test("Filling in a draft joins the bank email that already came")
    func draftMeetsEmail() async throws {
        let store = try await Self.store()
        try await store.record(Self.tap("d", "425"))
        try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 2)))
        let draft = try #require(try await drafts(store).first)
        _ = try await store.complete(draft, amount: .inr(paise: 425_00), merchant: "Cafe Mocha", accountID: Fixture.card.id)
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
    }

    @Test("A discarded draft does not come back")
    func discardDraft() async throws {
        let store = try await Self.store()
        try await store.record(Self.tap("d", nil))
        try await store.discard(try #require(try await drafts(store).first))
        #expect(try await store.record(Self.tap("d", nil)) == .replay)
        #expect(try await store.reviewItems().isEmpty)
    }

    // MARK: - Tap and email

    @Test("A tap and its email are one purchase in either order, with the same details", arguments: [
        ("Cafe Mocha", "CAFE MOCHA"), ("Blue Tokai Coffee", "BLUE TOKAI COFFEE ROASTERS BENGALURU"),
    ])
    func eitherOrder(shop: String, printed: String) async throws {
        var results: [LedgerEntry] = []
        for tapFirst in [true, false] {
            let store = try await Self.store()
            let tap = Self.tap("t", "₹425.00", shop, at: Fixture.date(15, 13))
            let email = MatchingTests.candidate("e", merchant: printed, reference: "R1", at: Fixture.date(15, 13, 2))
            if tapFirst {
                try await store.record(tap)
                try await store.ingest(email)
            } else {
                try await store.ingest(email)
                try await store.record(tap)
            }
            #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
            #expect(try await duplicates(store).isEmpty)
            let rows = try await store.confirmedRows(matching: .everything)
            #expect(rows.count == 1)
            results.append(try #require(rows.first?.entry))
        }
        for entry in results {
            #expect(entry.occurredAt == Fixture.date(15, 13) && entry.paymentMethod == .applePay && entry.merchantName == shop)
        }
    }

    @Test("A tap never overwrites what the user changed")
    func keepsEdits() async throws {
        let store = try await Self.store()
        guard case .created(let id) = try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 2))) else { Issue.record(); return }
        _ = try await store.update(id, with: EntryDraft(
            amount: .inr(paise: 425_00), merchantName: "Coffee with Asha", categoryID: SpendingCategory.shopping,
            isCategoryChosen: true, accountID: Fixture.card.id, paymentMethod: .card, occurredAt: Fixture.date(15, 13, 5)
        ))
        try await store.record(Self.tap("t"))
        let entry = try await store.entry(id)
        #expect(entry.merchantName == "Coffee with Asha" && entry.categoryID == SpendingCategory.shopping)
        #expect(entry.occurredAt == Fixture.date(15, 13, 5))
        #expect(try await store.entryCount() == 1)
    }

    @Test("A tap without a merchant is offered as a match, not merged by amount and time alone")
    func namelessTap() async throws {
        let store = try await Self.store()
        try await store.record(Self.tap("t", "₹425.00", nil))
        guard case .needsReview = try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 1))) else { Issue.record(); return }
        let pair = try #require(try await duplicates(store).first)
        _ = try await store.mergeDuplicate(pair.link.id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
    }

    @Test("A declined card settles the tap at zero, in either order", arguments: [true, false])
    func declined(tapFirst: Bool) async throws {
        let store = try await Self.store()
        let decline = MatchingTests.candidate("e", status: .failed, at: Fixture.date(15, 13, 1))
        if tapFirst { try await store.record(Self.tap("t")) }
        try await store.ingest(decline)
        if !tapFirst { try await store.record(Self.tap("t")) }
        #expect(try await store.spending() == .zero)
        #expect(try await store.entryCount() == 1)
    }

    // MARK: - Repeats

    @Test("Two real orders of the same amount at the same shop both survive with their emails", arguments: [
        [0, 1, 2, 3], [2, 3, 0, 1], [1, 0, 3, 2], [0, 2, 1, 3], [3, 1, 2, 0],
    ])
    func realRepeats(order: [Int]) async throws {
        let store = try await Self.store()
        for step in order {
            let hour = step % 2 == 0 ? 9 : 15
            if step < 2 {
                try await store.record(Self.tap("t\(step)", "₹100", at: Fixture.date(15, hour)))
            } else {
                try await store.ingest(MatchingTests.candidate(
                    "e\(step)", paise: -100_00, reference: "R\(step)", at: Fixture.date(15, hour, 1)
                ))
            }
        }
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 200_00), awaiting: .zero))
        #expect(try await store.entryCount() == 2)
        #expect(try await duplicates(store).isEmpty)
    }

    @Test("The same tap delivered again without an ID is a question, never a silent merge or a silent double")
    func possibleReplay() async throws {
        let store = try await Self.store()
        try await store.record(Self.tap("a"))
        guard case .needsReview = try await store.record(Self.tap("b", at: Fixture.date(15, 13, 0) + 2)) else { Issue.record(); return }
        #expect(try await store.entryCount() == 2)
        let pair = try #require(try await duplicates(store).first)
        _ = try await store.mergeDuplicate(pair.link.id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 425_00)))
    }

    @Test("Taps no bank ever confirmed come up in Review after three days, and one answer settles them")
    func unmatchedTaps() async throws {
        let store = try await Self.store()
        guard case .created(let id) = try await store.record(Self.tap("a")) else { Issue.record(); return }
        func unmatched(_ now: Date) async throws -> [LedgerEntry.ID] {
            for case .unmatchedTaps(let group) in try await store.reviewItems(now: now) { return group.rows.map(\.id) }
            return []
        }
        #expect(try await unmatched(Fixture.date(17, 13)).isEmpty)
        #expect(try await unmatched(Fixture.date(19, 13)) == [id])

        let undo = try await store.confirm([id])
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
        #expect(try await unmatched(Fixture.date(19, 13)).isEmpty)
        try await store.undo(undo)
        #expect(try await unmatched(Fixture.date(19, 13)) == [id])
    }

    // MARK: - On and off

    @Test("Nothing enters while Apple Pay is off, and the demo refuses taps")
    func off() async throws {
        let store = try await LedgerStore.fixture()
        await #expect(throws: LedgerError.sourceSessionEnded) { try await store.record(Self.tap()) }
        let demo = try await LedgerStore.fixture(kind: .demo)
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.record(Self.tap()) }
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.connectWallet(to: Fixture.card.id) }
    }

    @Test("Only a card or bank account can be chosen, and it can't be deleted while taps go to it")
    func chosenAccount() async throws {
        let store = try await Self.store()
        await #expect(throws: LedgerError.accountNotFound) { try await store.connectWallet(to: .init("nobody")) }
        await #expect(throws: LedgerError.accountNotFound) { try await store.connectWallet(to: Account.defaultCashID) }
        await #expect(throws: LedgerError.accountHasSource) { try await store.deleteAccount(Fixture.card.id) }

        // A new choice applies from now on. A tap made before it keeps its card.
        try await store.connectWallet(to: Fixture.bank.id)
        guard case .created(let old) = try await store.record(Self.tap("old")),
              case .created(let new) = try await store.record(Self.tap("new", account: nil, at: Fixture.date(14)))
        else { Issue.record(); return }
        #expect(try await store.entry(old).accountID == Fixture.card.id)
        #expect(try await store.entry(new).accountID == Fixture.bank.id)
    }

    @Test("Setup waits for the first tap, then shows the last one")
    func status() async throws {
        let store = try await Self.store()
        #expect(try await store.sourceSummary(.wallet)?.payments == 0)
        try await store.record(Self.tap("a", at: Fixture.date(15, 13)))
        try await store.record(Self.tap("b", nil, at: Fixture.date(14, 9)))
        let summary = try #require(try await store.sourceSummary(.wallet))
        #expect(summary.payments == 2 && summary.toReview == 1)
        #expect(summary.connection.lastSuccessAt == Fixture.date(15, 13) && summary.connection.accountID == Fixture.card.id)
    }

    @Test("Turning off keeps or removes what the taps added, and what a bank also saw stays", arguments: [true, false])
    func turnOff(removing: Bool) async throws {
        let store = try await Self.store()
        try await store.ingest(MatchingTests.candidate("e", merchant: "CAFE MOCHA", at: Fixture.date(15, 13, 2)))
        try await store.record(Self.tap("t"))
        try await store.record(Self.tap("alone", "₹90", at: Fixture.date(14)))
        try await store.record(Self.tap("draft", nil, at: Fixture.date(13)))
        try await store.disconnectSource(.wallet, removingEvidence: removing, now: Fixture.now)

        #expect(try await store.sourceSummary(.wallet) == nil)
        #expect(try await store.entryCount() == (removing ? 1 : 2))
        #expect(try await drafts(store).count == (removing ? 0 : 1))
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        if removing {
            // Back to exactly what the bank said.
            let entry = try #require(try await store.confirmedRows(matching: .everything).first?.entry)
            #expect(entry.occurredAt == Fixture.date(15, 13, 2) && entry.paymentMethod == .card && entry.merchantName == "CAFE MOCHA")
        }
    }

    @Test("Drafts are exported and erased with everything else")
    func exportAndErase() async throws {
        let store = try await Self.store()
        try await store.record(Self.tap("d", nil))
        #expect(try await store.export().drafts.count == 1)
        try await store.eraseAllRecords()
        #expect(try await store.export().drafts.isEmpty)
        #expect(try await store.sourceSummary(.wallet) == nil)
    }
}
