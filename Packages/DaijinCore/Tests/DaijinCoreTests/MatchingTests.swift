import Foundation
import Testing
@testable import DaijinCore

@Suite("Matching evidence to purchases")
struct MatchingTests {
    /// A bank alert for ₹425 at Cafe, unless told otherwise.
    static func candidate(
        _ id: String,
        source: PaymentObservation.Source = .email,
        paise: Int64 = -425_00,
        merchant: String = "Cafe Mocha",
        reference: String? = nil,
        account: Account.ID? = Fixture.card.id,
        hint: AccountHint? = nil,
        status: LedgerEntry.Lifecycle = .confirmed,
        at date: Date = Fixture.date(15, 13),
        exact: Bool = true,
        needsCheck: Bool = false
    ) -> ObservationCandidate {
        ObservationCandidate(
            source: source, transport: source == .email ? .gmail : .shortcut,
            sourceScope: "mailbox", sourceItemID: id,
            referenceKind: reference == nil ? nil : .bankReference, referenceValue: reference,
            accountID: account, accountHint: hint, kind: paise < 0 ? .purchase : .refund,
            amount: .inr(paise: paise), merchantText: merchant, status: status,
            eventAt: date, isEventTimeExact: exact, receivedAt: date + 30, parserVersion: "test/1", needsCheck: needsCheck
        )
    }

    private func duplicates(_ store: LedgerStore) async throws -> Int {
        try await store.reviewItems().count { if case .possibleDuplicate = $0 { true } else { false } }
    }

    @Test("A new alert becomes one entry, and the same item again is a replay")
    func createAndReplay() async throws {
        let store = try await LedgerStore.fixture()
        let outcome = try await store.ingest(Self.candidate("1"))
        guard case .created(let id) = outcome else { Issue.record("\(outcome)"); return }
        #expect(try await store.entry(id).amount == .inr(paise: -425_00))
        #expect(try await store.ingest(Self.candidate("1", paise: -999_00)) == .replay)
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
    }

    @Test("Deleting an imported purchase is final, and undo brings it back once")
    func deletedStaysDeleted() async throws {
        let store = try await LedgerStore.fixture()
        guard case .created(let id) = try await store.ingest(Self.candidate("1")) else { Issue.record(); return }
        let deletion = try await store.delete(id)
        #expect(try await store.ingest(Self.candidate("1")) == .replay)
        #expect(try await store.entryCount() == 0)
        try await store.undo(deletion.undo)
        #expect(try await store.entryCount() == 1)
    }

    @Test("Two real purchases of the same amount both survive")
    func equalPurchases() async throws {
        let store = try await LedgerStore.fixture()
        // Hours apart, with and without references.
        try await store.ingest(Self.candidate("1", at: Fixture.date(15, 9)))
        try await store.ingest(Self.candidate("2", at: Fixture.date(15, 15)))
        // Half an hour apart with their own references.
        try await store.ingest(Self.candidate("3", reference: "A1", at: Fixture.date(16, 9, 0)))
        try await store.ingest(Self.candidate("4", reference: "A2", at: Fixture.date(16, 9, 30)))
        #expect(try await store.spending().confirmed == .inr(paise: 4 * 425_00))
        #expect(try await duplicates(store) == 0)
    }

    @Test("Equal purchases minutes apart both count while Review asks", arguments: [nil, "A"])
    func closeTwins(reference: String?) async throws {
        let store = try await LedgerStore.fixture()
        try await store.ingest(Self.candidate("1", reference: reference.map { $0 + "1" }, at: Fixture.date(15, 13, 0)))
        let second = try await store.ingest(Self.candidate("2", reference: reference.map { $0 + "2" }, at: Fixture.date(15, 13, 4)))
        guard case .needsReview = second else { Issue.record("\(second)"); return }
        #expect(try await store.spending().confirmed == .inr(paise: 850_00))
        #expect(try await duplicates(store) == 1)
    }

    @Test("One purchase seen by several sources stays one, in every order")
    func everyOrder() async throws {
        let tap = Self.candidate("t", source: .wallet, status: .provisional, at: Fixture.date(15, 13, 0))
        let sms = Self.candidate("s", source: .sms, reference: "R9", at: Fixture.date(15, 13, 1))
        let email = Self.candidate("e", reference: "R9", at: Fixture.date(15, 13, 2))
        for order in [[tap, sms, email], [tap, email, sms], [sms, tap, email], [sms, email, tap], [email, tap, sms], [email, sms, tap]] {
            let store = try await LedgerStore.fixture()
            for item in order { try await store.ingest(item) }
            #expect(try await store.entryCount() == 1)
            #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
        }
    }

    @Test("A shared reference joins evidence days apart, but not across accounts, directions or amounts")
    func references() async throws {
        let store = try await LedgerStore.fixture()
        guard case .created(let id) = try await store.ingest(Self.candidate("1", source: .sms, reference: "R1")) else { Issue.record(); return }
        #expect(try await store.ingest(Self.candidate("2", merchant: "CM Foods", reference: "R1", at: Fixture.date(18))) == .attached(id))

        guard case .created = try await store.ingest(Self.candidate("3", reference: "R1", account: Fixture.bank.id, at: Fixture.date(19))),
              case .created = try await store.ingest(Self.candidate("4", paise: 425_00, reference: "R1", at: Fixture.date(19)))
        else { Issue.record(); return }

        // The same reference with another amount is counted as neither until checked.
        guard case .needsReview(let odd) = try await store.ingest(Self.candidate("5", paise: -500_00, reference: "R1", at: Fixture.date(19)))
        else { Issue.record(); return }
        #expect(try await store.entry(odd).lifecycle == .provisional)
    }

    @Test("Something typed by hand is never merged without asking")
    func manualEntry() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 425_00, merchant: "Coffee", at: Fixture.date(15, 11))
        guard case .needsReview = try await store.ingest(Self.candidate("1")) else { Issue.record(); return }
        #expect(try await store.entryCount() == 2)

        let item = try #require(try await store.reviewItems().first { if case .possibleDuplicate = $0 { true } else { false } })
        guard case .possibleDuplicate(let pair) = item else { return }
        _ = try await store.mergeDuplicate(pair.link.id)
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await store.ingest(Self.candidate("1")) == .replay)
    }

    @Test("An alert between two taps joins one of them, and the next alert the other")
    func severalCandidates() async throws {
        let store = try await LedgerStore.fixture()
        try await store.ingest(Self.candidate("t1", source: .wallet, status: .provisional, at: Fixture.date(15, 13, 0)))
        try await store.ingest(Self.candidate("t2", source: .wallet, status: .provisional, at: Fixture.date(15, 13, 12)))
        try await store.ingest(Self.candidate("e1", at: Fixture.date(15, 13, 5)))
        #expect(try await store.entryCount() == 2)
        try await store.ingest(Self.candidate("e2", at: Fixture.date(15, 13, 13)))
        #expect(try await store.entryCount() == 2)
        // Two taps this close may be one, and that was asked when the second came.
        #expect(try await store.spending().confirmed == .inr(paise: 850_00))
    }

    @Test("A decline and the retry that worked stay apart, and only the retry counts")
    func declineThenRetry() async throws {
        let store = try await LedgerStore.fixture()
        try await store.ingest(Self.candidate("1", status: .failed, at: Fixture.date(15, 13, 0)))
        try await store.ingest(Self.candidate("2", at: Fixture.date(15, 13, 1)))
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
        #expect(try await duplicates(store) == 0)
    }

    @Test("A decline that contradicts a debit is kept for Review in both orders", arguments: [true, false])
    func contradiction(debitFirst: Bool) async throws {
        let store = try await LedgerStore.fixture()
        let debit = Self.candidate("1", source: .sms, reference: "R1")
        let decline = Self.candidate("2", reference: "R1", status: .failed)
        for item in debitFirst ? [debit, decline] : [decline, debit] { try await store.ingest(item) }
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await store.reviewItems().contains { if case .alertsToCheck = $0 { true } else { false } })
    }

    // MARK: - Unsure readings

    @Test("An unsure reading waits, uncounted, until the user agrees")
    func unsureReading() async throws {
        let store = try await LedgerStore.fixture()
        guard case .needsReview(let id) = try await store.ingest(Self.candidate("1", needsCheck: true)) else { Issue.record(); return }
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 425_00)))
        // One question, not one about the reading and another about the shop.
        #expect(try await store.reviewItems().count == 1)

        let before = try await store.export().contents
        let undo = try await store.acceptAlerts([id])
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
        try await store.undo(undo)
        #expect(try await store.export().contents == before)
        _ = try await store.confirm(id)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await !store.reviewItems().contains { if case .alertsToCheck = $0 { true } else { false } })
    }

    @Test("Unsigned alerts in proven formats are one question, whatever their format, and doubtful ones stay out of it")
    func oneBatch() async throws {
        let store = try await LedgerStore.fixture()
        func read(_ id: String, _ version: String, _ paise: Int64, hour: Int, status: LedgerEntry.Lifecycle = .confirmed) -> ObservationCandidate {
            var item = Self.candidate(id, status: status, at: Fixture.date(14, hour), needsCheck: true)
            item.parserVersion = version
            item.amount = .inr(paise: -paise)
            return item
        }
        try await store.ingest(read("1", "axis.card.summary/1", 100_00, hour: 9))
        try await store.ingest(read("2", "hsbc.card.usage/1", 200_00, hour: 11))
        try await store.ingest(read("3", "axis.card.summary/1?", 300_00, hour: 13))
        try await store.ingest(read("4", "axis.card.spent/1", 400_00, hour: 15))
        let groups = try await store.reviewItems().compactMap { if case .alertsToCheck(let group) = $0 { group } else { nil } }
        #expect(groups.map(\.title) == ["Axis card alerts", "Axis card alerts", "Bank emails"])
        #expect(groups.map(\.atStake) == [.inr(paise: 400_00), .inr(paise: 300_00), .inr(paise: 300_00)])

        let batch = try #require(groups.last)
        let undo = try await store.acceptAlerts(batch.rows.map(\.id))
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 300_00), awaiting: .inr(paise: 700_00)))
        try await store.undo(undo)
        #expect(try await store.spending().confirmed == .zero)
    }

    @Test("A trusted report of the same payment vouches for an unsure reading, in either order", arguments: [true, false])
    func backedReading(unsureFirst: Bool) async throws {
        let store = try await LedgerStore.fixture()
        let sms = Self.candidate("s", source: .sms)
        let unsure = Self.candidate("e", needsCheck: true)
        for item in unsureFirst ? [unsure, sms] : [sms, unsure] { try await store.ingest(item) }
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 425_00), awaiting: .zero))
    }

    @Test("A tap alone can't turn an unsure reading into a confirmed payment", arguments: [true, false])
    func tapDoesNotVouch(tapFirst: Bool) async throws {
        let store = try await LedgerStore.fixture()
        let tap = Self.candidate("t", source: .wallet, status: .provisional)
        let unsure = Self.candidate("e", needsCheck: true)
        for item in tapFirst ? [tap, unsure] : [unsure, tap] { try await store.ingest(item) }
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 425_00)))
        #expect(try await store.reviewItems().contains { if case .alertsToCheck = $0 { true } else { false } })
    }

    // MARK: - Accounts

    @Test("An unknown card waits outside the ledger, and one answer files everything")
    func unknownCard() async throws {
        let store = try await LedgerStore.fixture()
        let hint = AccountHint(issuer: .axis, instrument: .card, digits: "4321")
        for id in ["1", "2"] {
            let item = Self.candidate(id, account: nil, hint: hint, at: Fixture.date(id == "1" ? 14 : 15))
            #expect(try await store.ingest(item) == .needsAccount)
            #expect(try await store.ingest(item) == .replay)
        }
        #expect(try await store.entryCount() == 0)
        guard case .unknownAccount(let group) = try #require(try await store.reviewItems().first) else { Issue.record(); return }
        #expect(group.payments.count == 2 && group.atStake == .inr(paise: 850_00))

        try await store.bind(hint, in: "mailbox", of: .email, to: Fixture.card.id)
        #expect(try await store.entryCount() == 2)
        #expect(try await store.heldObservations().isEmpty)
        // The answer sticks for later alerts, in this mailbox only.
        guard case .created = try await store.ingest(Self.candidate("3", account: nil, hint: hint, at: Fixture.date(17))) else { Issue.record(); return }
        var other = Self.candidate("4", account: nil, hint: hint)
        other.sourceScope = "another"
        #expect(try await store.ingest(other) == .needsAccount)
    }

    @Test("Only one account with the same bank, type and four digits is chosen without asking")
    func exactAccount() async throws {
        let store = try await LedgerStore.fixture()
        var card = Fixture.card
        card.lastFour = "4321"
        try await store.saveAccount(card)
        func outcome(_ id: String, _ hint: AccountHint) async throws -> IngestOutcome {
            try await store.ingest(Self.candidate(id, account: nil, hint: hint, at: Fixture.date(Int(id)!)))
        }
        guard case .created = try await outcome("1", .init(issuer: .axis, instrument: .card, digits: "4321")) else { Issue.record(); return }
        #expect(try await outcome("2", .init(issuer: .hsbc, instrument: .card, digits: "4321")) == .needsAccount)
        #expect(try await outcome("3", .init(issuer: .axis, instrument: .account, digits: "4321")) == .needsAccount)
        #expect(try await outcome("4", .init(issuer: .axis, instrument: .card, digits: "21")) == .needsAccount)
        try await store.saveAccount(Account(name: "Add-on", kind: .creditCard, issuer: .axis, lastFour: "4321", createdAt: Fixture.now))
        #expect(try await outcome("5", .init(issuer: .axis, instrument: .card, digits: "4321")) == .needsAccount)
    }

    @Test("The demo refuses anything real")
    func demoIsOutOfReach() async throws {
        let demo = try await LedgerStore.fixture(kind: .demo)
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.ingest(Self.candidate("1")) }
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.connectSource(.email, scope: "m", label: "m") }
    }

    @Test("A foreign purchase stays out of spending until its rupee cost is entered")
    func foreignAmount() async throws {
        let store = try await LedgerStore.fixture()
        var item = Self.candidate("1")
        item.amount = Money(minorUnits: -20_00, currencyCode: "USD")
        guard case .created(let id) = try await store.ingest(item) else { Issue.record(); return }
        #expect(try await store.spending() == .zero)
        _ = try await store.update(id, with: EntryDraft(
            amount: .inr(paise: 1_690_00), merchantName: "Cafe Mocha", accountID: Fixture.card.id,
            paymentMethod: .card, occurredAt: Fixture.date(15, 13)
        ))
        let settled = try await store.entry(id)
        #expect(settled.originalAmountMinor == -20_00 && settled.originalCurrencyCode == "USD")
        #expect(try await store.spending().confirmed == .inr(paise: 1_690_00))
    }
}
