import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("An account Daijin made by itself can be taken back (made-up payments only)")
struct NewAccountsTests {
    private let hint = AccountHint(issuer: .axis, instrument: .card, digits: "4321")
    private let card = Account(id: .init("made"), name: "Axis Credit Card", kind: .creditCard, issuer: .axis, lastFour: "4321", createdAt: Fixture.now)

    private var filing: AccountFiling { AccountFiling(hint: hint, source: .email, sourceScope: "mailbox", accountID: card.id) }

    private func payment(_ id: String, paise: Int64 = -425_00, day: Int = 15) -> ObservationCandidate {
        MatchingTests.candidate(id, paise: paise, account: nil, hint: hint, at: Fixture.date(day, 13))
    }

    /// Two payments from a card nobody has named yet.
    private func ledger() async throws -> LedgerStore {
        let store = try LedgerStore.inMemory(now: Fixture.now)
        #expect(try await store.ingest(payment("m1"), now: Fixture.now) == .needsAccount)
        #expect(try await store.ingest(payment("m2", paise: -180_00, day: 14), now: Fixture.now) == .needsAccount)
        return store
    }

    private func questions(_ store: LedgerStore) async throws -> [ReviewItem.HeldGroup] {
        try await store.reviewItems(now: Fixture.now).compactMap { if case .unknownAccount(let group) = $0 { group } else { nil } }
    }

    @Test("Its payments count, and undone they wait as before and the account is gone")
    func madeAndTakenBack() async throws {
        let store = try await ledger(), before = try await store.export().contents
        #expect(try await questions(store).map(\.wasTakenBack) == [false])

        let undo = try await store.makeAccounts([card], filing: [filing], now: Fixture.now)
        #expect(try await store.accounts().contains { $0.id == card.id })
        #expect(try await store.heldObservations().isEmpty)
        #expect(try await store.spending().confirmed == .inr(paise: 605_00))

        try await store.undo(undo)
        #expect(try await store.export().contents == before)
        #expect(try await store.heldObservations().count == 2)
        #expect(try await store.spending().confirmed == .zero)
        #expect(try await store.account(for: hint, in: "mailbox", of: .email) == nil)
        #expect(try await questions(store).map(\.wasTakenBack) == [true])
    }

    @Test("Taken back, the next payment asks too, until the user says which account it is")
    func asksFromThenOn() async throws {
        let store = try await ledger()
        try await store.undo(try await store.makeAccounts([card], filing: [filing], now: Fixture.now))
        #expect(try await store.ingest(payment("m3", day: 16), now: Fixture.now) == .needsAccount)
        let group = try #require(try await questions(store).first)
        #expect(group.payments.count == 3 && group.wasTakenBack)

        let own = Account(id: .init("own"), name: "My card", kind: .creditCard, issuer: .axis, lastFour: "4321", createdAt: Fixture.now)
        try await store.saveAccount(own)
        try await store.bind(hint, in: "mailbox", of: .email, to: own.id, now: Fixture.now)
        #expect(try await questions(store).isEmpty)
        #expect(try await store.entryCount() == 3)
        #expect(try await store.writer.read { try RefusedAccount.fetchCount($0) } == 0)
    }

    @Test("A tap that went over to the new card goes back to the one it was filed under")
    func tapGoesBack() async throws {
        let store = try await MessageLedgerTests.store(.wallet, .sms)
        try await store.record(WalletTap(
            id: "t", amountText: "₹1,425.00", merchantText: "Third Wave Coffee", cardLabel: "HSBC", time: nil,
            receivedAt: Fixture.date(15, 11, 21), accountID: MessageLedgerTests.axisCard.id
        ), now: Fixture.now)
        let sms = try MessageLedgerTests.sms(SyntheticSMS.hsbcCard, at: Fixture.date(15, 11, 21))
        #expect(try await store.ingest(sms, now: Fixture.now) == .needsAccount)
        let before = try await store.export().contents

        let made = Account(id: .init("made"), name: "HSBC Credit Card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.now)
        let named = try #require(sms.accountHint)
        let undo = try await store.makeAccounts(
            [made], filing: [AccountFiling(hint: named, source: sms.source, sourceScope: sms.sourceScope, accountID: made.id)], now: Fixture.now
        )
        #expect(try await store.export().entries.map(\.accountID) == [made.id])
        try await store.undo(undo)
        #expect(try await store.export().contents == before)
        #expect(try await store.export().entries.map(\.accountID) == [MessageLedgerTests.axisCard.id])
    }

    @Test("Once more has come to stand on it, or the user changed it, it can't be taken back", arguments: [true, false])
    func tooLate(byPayment: Bool) async throws {
        let store = try await ledger()
        let undo = try await store.makeAccounts([card], filing: [filing], now: Fixture.now)
        if byPayment {
            try await store.ingest(payment("m3", day: 16), now: Fixture.now)
        } else {
            var renamed = card
            renamed.name = "Travel card"
            try await store.saveAccount(renamed)
        }
        let before = try await store.export().contents
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(undo) }
        #expect(try await store.export().contents == before)
        #expect(try await questions(store).isEmpty)
    }

    @Test("All or nothing, and never in the sample")
    func allOrNothing() async throws {
        let store = try await ledger(), before = try await store.export().contents
        var nameless = card
        nameless.name = " "
        await #expect(throws: LedgerError.accountNameMissing) { try await store.makeAccounts([nameless], filing: [filing], now: Fixture.now) }
        // The second one is for an account that isn't there.
        let stray = AccountFiling(hint: AccountHint(issuer: .hsbc, instrument: .card, digits: "9876"), source: .email, sourceScope: "mailbox", accountID: .init("nowhere"))
        await #expect(throws: LedgerError.accountNotFound) { try await store.makeAccounts([card], filing: [filing, stray], now: Fixture.now) }
        #expect(try await store.export().contents == before)
        let sample = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
        await #expect(throws: LedgerError.wrongLedgerKind) { try await sample.makeAccounts([card], filing: [], now: Fixture.now) }
    }
}
