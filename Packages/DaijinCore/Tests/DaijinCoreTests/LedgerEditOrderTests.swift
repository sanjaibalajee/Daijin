import Foundation
import Testing
@testable import DaijinCore

/// What the user changes, deletes or types between two reports of one payment,
/// and what is left when a source goes away.
@Suite("Edits between reports of one payment (made-up shops only)")
struct LedgerEditOrderTests {
    private func total(_ store: LedgerStore) async throws -> Int64 {
        let total = try await store.spending()
        return total.confirmed.minorUnits + total.awaiting.minorUnits
    }

    private func duplicates(_ store: LedgerStore) async throws -> [ReviewItem.DuplicatePair] {
        try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }
    }

    private func edit(
        _ id: LedgerEntry.ID, in store: LedgerStore, paise: Int64? = nil, at date: Date? = nil
    ) async throws {
        let entry = try await store.entry(id)
        _ = try await store.update(id, with: EntryDraft(
            amount: paise.map(Money.inr(paise:)) ?? entry.amount.magnitude, merchantName: entry.merchantName, categoryID: entry.categoryID,
            accountID: entry.accountID, paymentMethod: entry.paymentMethod, occurredAt: date ?? entry.occurredAt
        ), now: Fixture.now)
    }

    // MARK: - A share

    @Test("The bank's alert joins a tap the user cut down to their share")
    func shareBeforeAlert() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t", "₹1,200.00", at: Fixture.date(15, 20))) else { Issue.record(); return }
        try await edit(id, in: store, paise: 400_00)
        try await store.ingest(MatchingTests.candidate("e", paise: -1_200_00, at: Fixture.date(15, 20, 1)))
        #expect(try await store.entryCount() == 1)
        #expect(try await total(store) == 400_00)
    }

    @Test("Merging a share with the whole payment keeps the share, whichever stays", arguments: ["s", "e"])
    func mergedShare(edited: String) async throws {
        let store = try await LedgerStore.fixture()
        guard case .created(let first) = try await store.ingest(MatchingTests.candidate("s", source: .sms, paise: -1_200_00)),
              case .needsReview(let second) = try await store.ingest(MatchingTests.candidate("e", paise: -1_200_00, merchant: "Blue Lantern Foods"))
        else { Issue.record(); return }
        try await edit(edited == "s" ? first : second, in: store, paise: 400_00)
        let pair = try #require(try await duplicates(store).first)
        let merged = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        #expect(try await store.entryCount() == 1)
        #expect(try await total(store) == 400_00)
        #expect(try await store.detail(for: merged.entryID).overrides.contains(.amount))
        try await store.undo(merged.undo)
        #expect(try await total(store) == 1_600_00)
    }

    @Test("A share of a payment that failed and came back is nothing, whichever came first", arguments: [true, false])
    func shareOfReturned(editFirst: Bool) async throws {
        let store = try await MessageLedgerTests.store(.sms)
        let paid = try #require(try await store.ingest(MessageLedgerTests.sms(SyntheticSMS.axisUPI, at: Fixture.date(15, 9)), now: Fixture.now).entryID)
        if editFirst { try await edit(paid, in: store, paise: 100_00) }
        let back = "INR 340.50 credited to your Axis Bank A/c no. XX0043 on 15-12-26 as reversal of failed UPI payment."
        try await store.ingest(MessageLedgerTests.sms(back, at: Fixture.date(15, 18)), now: Fixture.now)
        _ = try await store.acceptAlerts(store.export().entries.map(\.id), now: Fixture.now)
        if !editFirst { try await edit(paid, in: store, paise: 100_00) }
        #expect(try await total(store) == 0)
    }

    @Test("Undoing a move to another account gives back the kind of the money that came in there")
    func undoneMoveOfShare() async throws {
        let store = try await MessageLedgerTests.store(.sms)
        let paid = try #require(try await store.ingest(MatchingTests.candidate(
            "p", paise: -340_50, merchant: "Lakshmi Stores", account: MessageLedgerTests.hsbcBank.id, at: Fixture.date(15, 9)
        )).entryID)
        try await edit(paid, in: store, paise: 100_00)
        let text = "INR 340.50 credited to your Axis Bank A/c no. XX0043 on 15-12-26 as reversal of failed UPI payment."
        let back = try #require(try await store.ingest(MessageLedgerTests.sms(text, at: Fixture.date(15, 18)), now: Fixture.now).entryID)
        _ = try await store.acceptAlerts([back], now: Fixture.now)
        #expect(try await store.entry(back).kind == .income)

        let entry = try await store.entry(paid)
        let moved = try await store.update(paid, with: EntryDraft(
            amount: entry.amount.magnitude, merchantName: entry.merchantName, categoryID: entry.categoryID,
            accountID: MessageLedgerTests.axisBank.id, paymentMethod: entry.paymentMethod, occurredAt: entry.occurredAt
        ), now: Fixture.now)
        #expect(try await store.entry(back).kind == .ownTransfer)
        try await store.undo(moved.undo)
        #expect(try await store.entry(back).kind == .income)
        #expect(try await total(store) == 100_00)
    }

    // MARK: - A time

    @Test("An alert still finds the purchase whose time the user changed", arguments: [Fixture.date(15, 10), Fixture.date(13, 13)])
    func movedBeforeAlert(to moment: Date) async throws {
        let store = try await LedgerStore.fixture()
        guard case .created(let id) = try await store.ingest(MatchingTests.candidate("s", source: .sms)) else { Issue.record(); return }
        try await edit(id, in: store, at: moment)
        try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 1)))
        #expect(try await store.entryCount() == 1)
        #expect(try await store.entry(id).occurredAt == moment)
    }

    @Test("Merging keeps the date the user set")
    func mergedDate() async throws {
        let store = try await LedgerStore.fixture()
        let night = Fixture.date(30, 23, 50, month: 11), mine = Fixture.date(1, 0, 30)
        guard case .created(let id) = try await store.ingest(MatchingTests.candidate("s", source: .sms, at: night)) else { Issue.record(); return }
        try await edit(id, in: store, at: mine)
        guard case .needsReview = try await store.ingest(MatchingTests.candidate("e", merchant: "Blue Lantern Foods", at: night)) else { Issue.record(); return }
        let pair = try #require(try await duplicates(store).first)
        let merged = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        #expect(try await store.entry(merged.entryID).occurredAt == mine)
    }

    // MARK: - Deleting

    @Test("A deleted purchase stays deleted when another source reports it")
    func deletedForEverySource() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        _ = try await store.delete(id, now: Fixture.now)
        for (item, source) in [("e", PaymentObservation.Source.email), ("s", .sms)] {
            #expect(try await store.ingest(MatchingTests.candidate(item, source: source, at: Fixture.date(15, 13, 1))) == .replay)
        }
        #expect(try await store.entryCount() == 0)
        // Each source has told of it now, so the next one is another purchase.
        try await store.ingest(MatchingTests.candidate("e2", at: Fixture.date(15, 13, 5)))
        #expect(try await total(store) == 425_00)
    }

    @Test("Another shop, another amount and the bank's statement are not the deleted purchase")
    func deletedIsOnlyThatOne() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        _ = try await store.delete(id, now: Fixture.now)
        try await store.ingest(MatchingTests.candidate("shop", merchant: "Green Lantern Books", at: Fixture.date(15, 13, 1)))
        try await store.ingest(MatchingTests.candidate("amount", paise: -90_00, at: Fixture.date(15, 13, 1)))
        try await store.ingest(MatchingTests.candidate("later", at: Fixture.date(15, 18)))
        #expect(try await store.entryCount() == 3)

        let other = try await WalletLedgerTests.store()
        guard case .created(let tapped) = try await other.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        _ = try await other.delete(tapped, now: Fixture.now)
        try await other.importStatement(try StatementImportTests.card([("15/12/2026", "CAFE MOCHA", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await total(other) == 425_00)
    }

    @Test("What was paid again after the deletion is another purchase")
    func paidAfterDeletion() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        _ = try await store.delete(id, now: Fixture.date(15, 13, 5))
        // It only says when it arrived, which banks do late.
        var late = MatchingTests.candidate("s", source: .sms, at: Fixture.date(15, 13, 8), exact: false)
        late.receivedAt = late.eventAt
        #expect(try await store.ingest(late) == .replay)
        try await store.ingest(MatchingTests.candidate("e", at: Fixture.date(15, 13, 8)))
        #expect(try await total(store) == 425_00)
    }

    @Test("Undoing a deletion lets the other sources speak of the purchase again")
    func undoneDeletion() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        let deletion = try await store.delete(id, now: Fixture.now)
        let email = MatchingTests.candidate("e", at: Fixture.date(15, 13, 1))
        #expect(try await store.ingest(email) == .replay)
        #expect(try await store.export().deletedPayments.map(\.source) == [.email, .wallet])
        try await store.undo(deletion.undo)
        #expect(try await store.export().deletedPayments.isEmpty)
        #expect(try await store.ingest(email) == .attached(id))
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
    }

    // MARK: - Typing

    @Test("Typing what a source already reported is asked about too")
    func typedAfterwards() async throws {
        let store = try await LedgerStore.fixture()
        try await store.ingest(MatchingTests.candidate("e"))
        try await store.add(paise: 425_00, merchant: "Coffee", at: Fixture.date(15, 13, 10))
        #expect(try await duplicates(store).count == 1)
        // Two days later, and cash, are other purchases.
        try await store.add(paise: 425_00, merchant: "Coffee", at: Fixture.date(13, 9))
        try await store.add(paise: 425_00, merchant: "Coffee", account: Account.defaultCashID, at: Fixture.date(15, 13, 10))
        #expect(try await duplicates(store).count == 1)
    }

    // MARK: - Money that came back

    @Test("Money that came back takes nothing off once its payment is removed with its source")
    func removedDebit() async throws {
        let store = try await MessageLedgerTests.store(.sms, .email)
        try await store.ingest(MessageLedgerTests.sms(SyntheticSMS.axisUPI, at: Fixture.date(15, 9)), now: Fixture.now)
        let back = "We wish to inform you that your A/c no. XX0043 has been credited with INR 340.50 on 15-12-2026 at 16:00:34 IST by UPI/CRADJ/512345678901/15-12-26. To check your available balance, please click here."
        try await store.ingest(MessageLedgerTests.gmail(back, at: Fixture.date(15, 16, 1)), now: Fixture.now)
        _ = try await store.acceptAlerts(store.export().entries.map(\.id), now: Fixture.now)
        #expect(try await store.spending().confirmed == .zero)
        try await store.disconnectSource(.sms, removingEvidence: true, now: Fixture.now)
        #expect(try await store.entryCount() == 1)
        #expect(try await store.spending().confirmed == .zero)
    }

    @Test("Without the word that it came back, a payment waits for the user again", arguments: [true, false])
    func returnedNoMore(byDeleting: Bool) async throws {
        let store = try await MessageLedgerTests.store(.sms, .email)
        let paid = try #require(try await store.ingest(MessageLedgerTests.sms(SyntheticSMS.axisUPIPerson, at: Fixture.date(15, 21, 11)), now: Fixture.now).entryID)
        let text = "We wish to inform you that your A/c no. XX0043 has been credited with INR 500.00 on 16-12-2026 at 09:00:34 IST by UPI/CRADJ/612345678901/16-12-26. To check your available balance, please click here."
        let back = try #require(try await store.ingest(MessageLedgerTests.gmail(text, at: Fixture.date(16, 9, 1)), now: Fixture.now).entryID)
        _ = try await store.acceptAlerts([paid, back], now: Fixture.now)
        #expect(try await store.entry(paid).kind == .ownTransfer)
        if byDeleting {
            _ = try await store.delete(back, now: Fixture.now)
        } else {
            try await store.disconnectSource(.email, removingEvidence: true, now: Fixture.now)
        }
        #expect(try await store.entryCount() == 1)
        #expect(try await store.entry(paid).kind == .unresolved)
    }

    // MARK: - Declines

    @Test("An answer about a decline is not asked for twice")
    func declineAnsweredOnce() async throws {
        let store = try await WalletLedgerTests.store()
        guard case .created(let id) = try await store.record(WalletLedgerTests.tap("t")) else { Issue.record(); return }
        _ = try await store.confirm([id])
        try await store.ingest(MatchingTests.candidate("e", status: .failed, at: Fixture.date(15, 13, 1)))
        #expect(try await !store.reviewItems().isEmpty)
        _ = try await store.settleDecline(id, wentThrough: true)
        try await store.ingest(MatchingTests.candidate("s", source: .sms, at: Fixture.date(15, 13, 1)))
        #expect(try await store.reviewItems().isEmpty)
    }
}
