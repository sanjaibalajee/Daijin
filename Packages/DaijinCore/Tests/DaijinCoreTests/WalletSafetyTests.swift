import Foundation
import Testing
@testable import DaijinCore

/// Cases a review of Phase 3 turned up: what the user said or typed must
/// survive taps, declines, separating and turning Apple Pay off.
@Suite("Taps and the user's own word")
struct WalletSafetyTests {
    private func tap(_ id: String = "t", _ amount: String? = "₹425.00", _ shop: String? = "Cafe Mocha", at date: Date = Fixture.date(15, 13)) -> WalletTap {
        WalletLedgerTests.tap(id, amount, shop, at: date)
    }

    @Test("Turning off with removal keeps what the user confirmed, and what they typed an amount for")
    func removalKeepsTheUsersWord() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let confirmed) = try await store.record(tap("yes")) else { Issue.record(); return }
        _ = try await store.confirm([confirmed])
        try await store.record(tap("typed", nil, "Bakery", at: Fixture.date(14)))
        for case .draft(let draft) in try await store.reviewItems() {
            _ = try await store.complete(draft, amount: .inr(paise: 180_00), merchant: "Bakery", accountID: Fixture.card.id)
        }
        try await store.record(tap("alone", "₹90", "Kiosk", at: Fixture.date(13)))

        try await store.disconnectSource(.wallet, removingEvidence: true, now: Fixture.now)
        #expect(try await store.entryCount() == 2)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 605_00), awaiting: .zero))
        // They stand on the user's word now, like anything typed by hand.
        #expect(try await store.detail(for: confirmed).observations.map(\.source) == [.manual])
    }

    @Test("A decline after the user confirmed the tap asks which is right", arguments: [true, false])
    func declineAfterConfirming(wentThrough: Bool) async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(tap()) else { Issue.record(); return }
        _ = try await store.confirm([id])
        let outcome = try await store.ingest(MatchingTests.candidate("e", status: .failed, at: Fixture.date(15, 13, 1)))
        #expect(outcome == .needsReview(id))
        func declined() async throws -> [LedgerEntry.ID] {
            try await store.reviewItems().compactMap { if case .declined(let row) = $0 { row.id } else { nil } }
        }
        #expect(try await declined() == [id])
        #expect(try await store.reviewItems().count == 1)

        let undo = try await store.settleDecline(id, wentThrough: wentThrough)
        #expect(try await store.spending().confirmed == .inr(paise: wentThrough ? 425_00 : 0))
        #expect(try await store.entry(id).lifecycle == (wentThrough ? .confirmed : .failed))
        // What is left to ask is only what a counted purchase was for.
        #expect(try await store.reviewItems().count == (wentThrough ? 1 : 0))
        #expect(try await declined().isEmpty)
        try await store.undo(undo)
        #expect(try await declined() == [id])
    }

    @Test("A purchase typed by hand never merges with a tap or an email at the same shop without asking")
    func typedAtTheSameShop() async throws {
        let store = try await WalletLedgerTests.store()
        let typed = try await store.add(paise: 425_00, merchant: "Cafe Mocha", at: Fixture.date(15, 13))
        guard case .needsReview = try await store.record(tap(at: Fixture.date(15, 13, 10))) else { Issue.record(); return }
        #expect(try await store.entryCount() == 2)
        let entry = try await store.entry(typed)
        #expect(entry.occurredAt == Fixture.date(15, 13) && entry.paymentMethod == .card)
    }

    @Test("Separating a tap gives the bank's purchase its own details back")
    func separating() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.ingest(MatchingTests.candidate("e", merchant: "CAFE MOCHA", at: Fixture.date(15, 13, 2)))
        else { Issue.record(); return }
        try await store.record(tap())
        let observation = try #require(try await store.detail(for: id).observations.first { $0.source == .wallet })
        let change = try await store.split(observation.id)
        let bank = try await store.entry(id)
        #expect(bank.occurredAt == Fixture.date(15, 13, 2) && bank.paymentMethod == .card && bank.merchantName == "CAFE MOCHA")
        #expect(try await store.entry(change.entryID).paymentMethod == .applePay)
        try await store.undo(change.undo)
        #expect(try await store.entry(id).paymentMethod == .applePay)
    }

    @Test("A separated tap without a merchant still has a name")
    func separatingNameless() async throws {
        let store = try await WalletLedgerTests.store()
        try await store.record(tap("t", "₹425.00", nil))
        try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 1)))
        let item = try #require(try await store.reviewItems().first { if case .possibleDuplicate = $0 { true } else { false } })
        guard case .possibleDuplicate(let pair) = item else { return }
        _ = try await store.mergeDuplicate(pair.link.id)
        let row = try #require(try await store.confirmedRows(matching: .everything).first)
        let observation = try #require(try await store.detail(for: row.id).observations.first { $0.source == .wallet })
        let change = try await store.split(observation.id)
        #expect(try await store.entry(change.entryID).merchantName.isEmpty == false)
    }

    @Test("Turning on again waits for a new first tap, even though the old ones were kept")
    func secondSetup() async throws {
        let store = try await WalletLedgerTests.store()
        try await store.record(tap(), now: Fixture.now)
        #expect(try await store.sourceSummary(.wallet)?.sinceConnecting == 1)
        try await store.disconnectSource(.wallet, removingEvidence: false, now: Fixture.now)
        try await store.connectWallet(to: Fixture.card.id, now: Fixture.now + 60)
        #expect(try await store.sourceSummary(.wallet)?.sinceConnecting == 0)
        try await store.record(tap("new", at: Fixture.date(16, 18, 5)), now: Fixture.now + 300)
        #expect(try await store.sourceSummary(.wallet)?.sinceConnecting == 1)
    }
}
