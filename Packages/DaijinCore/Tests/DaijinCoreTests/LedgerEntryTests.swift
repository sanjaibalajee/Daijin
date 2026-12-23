import Foundation
import Testing
@testable import DaijinCore

@Suite("Adding, editing, deleting and undo")
struct LedgerEntryTests {
    @Test("Every change can be undone exactly")
    func undoRestoresEverything() async throws {
        let store = try await LedgerStore.fixture()
        let purchase = try await store.add(paise: 425_00, merchant: "Lakshmi Stores")
        let transfer = try await store.add(.cardRepayment, paise: 900_00, counterpart: Fixture.bank.id)

        func check(_ change: () async throws -> LedgerUndo, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let before = try await store.export().contents
            let undo = try await change()
            #expect(try await store.export().contents != before, sourceLocation: sourceLocation)
            try await store.undo(undo)
            #expect(try await store.export().contents == before, sourceLocation: sourceLocation)
        }

        let edit = EntryDraft(
            amount: .inr(paise: 500_00), merchantName: "Lakshmi Supermarket", categoryID: SpendingCategory.groceries,
            accountID: Fixture.bank.id, paymentMethod: .upi, occurredAt: Fixture.date(14), note: "Rice"
        )
        try await check { try await store.add(edit).undo }
        try await check { try await store.update(purchase, with: edit).undo }
        try await check { try await store.delete(purchase).undo }
        try await check { try await store.delete(transfer).undo }
        try await check { try await store.categorize(purchase, as: SpendingCategory.groceries, scope: .justThisOne).undo }
        try await check { try await store.categorize(purchase, as: SpendingCategory.groceries, scope: .rememberForMerchant).undo }
        try await check { try await store.markAsOwnTransfer(purchase).undo }
    }

    @Test("A category picked while renaming the shop is kept", arguments: [true, false])
    func choosingWhileRenaming(isChosen: Bool) async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(paise: 300_00, merchant: "Swiggy")
        let automatic = try await store.entry(id)
        #expect(automatic.categoryID == SpendingCategory.foodDelivery && automatic.categorySource == .alias)

        let draft = EntryDraft(
            amount: .inr(paise: 300_00), merchantName: "Corner Shop",
            categoryID: SpendingCategory.foodDelivery, isCategoryChosen: isChosen,
            accountID: automatic.accountID, paymentMethod: automatic.paymentMethod, occurredAt: automatic.occurredAt
        )
        _ = try await store.update(id, with: draft)
        let renamed = try await store.entry(id)
        #expect(renamed.categoryID == (isChosen ? SpendingCategory.foodDelivery : nil))
        #expect(renamed.categorySource == (isChosen ? .explicit : nil))
    }

    @Test("Undo refuses to overwrite a later change")
    func undoConflict() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(paise: 425_00)
        let first = try await store.categorize(id, as: SpendingCategory.groceries, scope: .justThisOne)
        _ = try await store.categorize(id, as: SpendingCategory.shopping, scope: .justThisOne)
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(first.undo) }
        #expect(try await store.entry(id).categoryID == SpendingCategory.shopping)
    }

    @Test("Deleting either side of a transfer removes both")
    func transfersStayWhole() async throws {
        let store = try await LedgerStore.fixture()
        let leaving = try await store.add(.cardRepayment, paise: 900_00, counterpart: Fixture.bank.id)
        let arriving = try #require(try await store.detail(for: leaving).related.first).row.id
        #expect(try await store.entry(leaving).accountID == Fixture.bank.id)
        #expect(try await store.entry(arriving).amount == .inr(paise: 900_00))

        // Shown once overall, and once within each account.
        #expect(try await store.activity(matching: .everything, calendar: Fixture.calendar).rowCount == 1)
        for account in [Fixture.card.id, Fixture.bank.id] {
            let filter = LedgerFilter(accountID: account)
            #expect(try await store.activity(matching: filter, calendar: Fixture.calendar).rowCount == 1)
        }

        _ = try await store.delete(arriving)
        #expect(try await store.entryCount() == 0)
    }

    @Test("Editing one side of a transfer moves both")
    func editingTransfer() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(.cardRepayment, paise: 900_00, counterpart: Fixture.bank.id)
        _ = try await store.update(id, with: EntryDraft(
            kind: .cardRepayment, amount: .inr(paise: 950_00), accountID: Fixture.card.id,
            paymentMethod: .bankTransfer, occurredAt: Fixture.date(14)
        ))
        let detail = try await store.detail(for: id)
        #expect(detail.row.entry.amount == .inr(paise: -950_00))
        #expect(detail.related.first?.row.entry.amount == .inr(paise: 950_00))
    }

    @Test("Rejects amounts and accounts that make no sense")
    func validation() async throws {
        let store = try await LedgerStore.fixture()
        await #expect(throws: LedgerError.amountMustBePositive) { try await store.add(paise: 0) }
        await #expect(throws: LedgerError.amountMustBePositive) { try await store.add(paise: -5) }
        await #expect(throws: LedgerError.amountTooLarge) { try await store.add(paise: .max) }
        await #expect(throws: LedgerError.accountNotFound) { try await store.add(paise: 1, account: .init("gone")) }
        await #expect(throws: LedgerError.repaymentNeedsCard) {
            try await store.add(.cardRepayment, paise: 1, account: Fixture.bank.id)
        }
        await #expect(throws: LedgerError.transferNeedsTwoAccounts) {
            try await store.add(.ownTransfer, paise: 1, account: Fixture.bank.id, counterpart: Fixture.bank.id)
        }
        #expect(try await store.entryCount() == 0)
    }

    @Test("Only unused accounts can be deleted")
    func accountDeletion() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 1_00)
        await #expect(throws: LedgerError.accountInUse) { try await store.deleteAccount(Fixture.card.id) }
        try await store.deleteAccount(Fixture.bank.id)
        var badDigits = Fixture.card
        badDigits.lastFour = "12a4"
        await #expect(throws: LedgerError.invalidLastFour) { try await store.saveAccount(badDigits) }
    }

    @Test("Confirming a provisional tap moves it into the confirmed total")
    func confirming() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -312_00))
        let change = try await store.confirm(id)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 312_00), awaiting: .zero))
        try await store.undo(change.undo)
        #expect(try await store.spending() == SpendingTotal(confirmed: .zero, awaiting: .inr(paise: 312_00)))
    }

    @Test("Wrongly matched evidence can be split out and put back")
    func splitting() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.purchase, .provisional, amount: .inr(paise: -100_00))
        for (source, status) in [(PaymentObservation.Source.wallet, LedgerEntry.Lifecycle.provisional), (.sms, .confirmed)] {
            try await store.attach(PaymentObservation(
                entryID: id, source: source, transport: .shortcut, sourceScope: "test", sourceItemID: "1",
                amount: .inr(paise: -100_00), merchantText: "Cafe", status: status,
                eventAt: Fixture.date(15), receivedAt: Fixture.date(15), parserVersion: "test"
            ))
        }
        let sms = try #require(try await store.detail(for: id).observations.first { $0.source == .sms })
        let before = try await store.export().contents
        let change = try await store.split(sms.id)

        #expect(try await store.entry(id).lifecycle == .provisional)
        #expect(try await store.entry(change.entryID).lifecycle == .confirmed)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 100_00), awaiting: .inr(paise: 100_00)))

        // The last piece of evidence has nothing to be separated from.
        await #expect(throws: LedgerError.unsupportedEdit) { try await store.split(sms.id) }
        try await store.undo(change.undo)
        #expect(try await store.export().contents == before)
    }

    @Test("Search treats % and _ as ordinary characters")
    func searchEscaping() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 1_00, merchant: "100% Juice")
        try await store.add(paise: 2_00, merchant: "Juice bar")
        let percent = try await store.activity(matching: LedgerFilter(searchText: "%"), calendar: Fixture.calendar)
        #expect(percent.rowCount == 1)
        #expect(percent.total.confirmed == .inr(paise: 1_00))
        let juice = try await store.activity(matching: LedgerFilter(searchText: " juice "), calendar: Fixture.calendar)
        #expect(juice.rowCount == 2)
    }

    @Test("Export carries paise, and a merchant name cannot become a formula")
    func export() async throws {
        let store = try await LedgerStore.fixture()
        try await store.add(paise: 1_234_50, merchant: "=HYPERLINK(\"x\")")
        let export = try await store.export()
        let csv = String(decoding: export.csvData(calendar: Fixture.calendar), as: UTF8.self)
        #expect(csv.contains("\"'=HYPERLINK(\"\"x\"\")\",-1234.50,INR"))
        #expect(String(decoding: try export.jsonData(), as: UTF8.self).contains("\"amountMinor\" : -123450"))
    }

    @Test("Evidence splits out with its own direction after the entry became a refund")
    func splittingRefund() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(paise: 100_00, merchant: "Cafe")
        let sms = PaymentObservation(
            entryID: id, source: .sms, transport: .shortcut, sourceScope: "test", sourceItemID: "1",
            amount: .inr(paise: -100_00), merchantText: "Cafe", status: .confirmed,
            eventAt: Fixture.date(15), receivedAt: Fixture.date(15), parserVersion: "test"
        )
        try await store.attach(sms)
        _ = try await store.update(id, with: EntryDraft(
            kind: .refund, amount: .inr(paise: 100_00), merchantName: "Cafe",
            accountID: Fixture.card.id, paymentMethod: .card, occurredAt: Fixture.date(15)
        ))
        let split = try await store.split(sms.id)
        #expect(try await store.entry(split.entryID).kind == .purchase)
        #expect(try await store.spending() == .zero)
    }

    @Test("A decline settles a tap, but not a confirmed debit, in either order", arguments: [
        ([LedgerEntry.Lifecycle.provisional, .failed], LedgerEntry.Lifecycle.failed),
        ([.failed, .provisional], .failed),
        ([.confirmed, .failed], .confirmed),
        ([.failed, .confirmed], .confirmed),
    ])
    func declines(statuses: [LedgerEntry.Lifecycle], expected: LedgerEntry.Lifecycle) async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.purchase, statuses[0], amount: .inr(paise: -100_00))
        try await store.attach(PaymentObservation(
            entryID: id, source: .sms, transport: .shortcut, sourceScope: "test", sourceItemID: "1",
            amount: .inr(paise: -100_00), merchantText: "Cafe", status: statuses[1],
            eventAt: Fixture.date(15), receivedAt: Fixture.date(15), parserVersion: "test"
        ))
        #expect(try await store.entry(id).lifecycle == expected)
    }
}
