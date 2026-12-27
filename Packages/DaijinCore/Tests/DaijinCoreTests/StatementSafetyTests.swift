import Foundation
import Testing
@testable import DaijinCore

/// Ways a statement could count money twice, lose it, or look checked when it
/// isn't. Every file here is SYNTHETIC.
@Suite("Statements that nearly went wrong")
struct StatementSafetyTests {
    typealias Synthetic = SyntheticStatement

    private func store() async throws -> LedgerStore { try await StatementImportTests.store() }
    private func card(_ rows: [(String, String, Int)], opening: Int = 0, period: String = "01/12/2026 to 31/12/2026", trusted: Bool = true) throws -> StatementReadout {
        try StatementImportTests.card(rows, opening: opening, period: period, trusted: trusted)
    }
    private func account(_ rows: [String], opening: String, closing: String) throws -> StatementReadout {
        try StatementImportTests.read(Synthetic.axisAccount(opening: opening, closing: closing, rows: rows, extra: []))
    }
    private func alert(
        _ item: String, _ paise: Int64, _ merchant: String, kind: LedgerEntry.Kind = .purchase, account: Account.ID = Fixture.card.id,
        currency: String = "INR", at date: Date
    ) -> ObservationCandidate {
        ObservationCandidate(
            source: .email, transport: .gmail, sourceScope: "mail", sourceItemID: item, accountID: account, kind: kind,
            amount: Money(minorUnits: paise, currencyCode: currency), merchantText: merchant, status: .confirmed,
            eventAt: date, receivedAt: date, parserVersion: "test/1"
        )
    }
    private func entries(_ store: LedgerStore) async throws -> [LedgerEntry] { try await store.export().entries }
    private func duplicate(_ store: LedgerStore) async throws -> ReviewItem.DuplicatePair? {
        try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }.first
    }
    private func question(_ store: LedgerStore) async throws -> StatementQuestion? {
        try await store.reviewItems().compactMap { if case .statementRow(let question) = $0 { question } else { nil } }.first
    }

    // MARK: - Reading

    @Test("Colons, whole rupees, ISO dates and huge numbers never crash or vanish")
    func oddCells() throws {
        let colons = try StatementFile().read(Data([
            "Axis Bank Credit Card Statement", "Customer Name,:,SOMEONE", ":", "Card No,:,XXXX XXXX XXXX 1234", "Statement Period,:,01/12/2026 to 31/12/2026",
            "Date,Transaction Details,Amount (INR),Debit/Credit", "15/12/2026,CAFE,425,Debit",
        ].joined(separator: "\n").utf8), password: nil, now: Fixture.now)
        #expect(colons.digits == "1234" && colons.period != nil && colons.rows.count == 1)

        let lost = try account(["02/12/2026,POS/KIOSK,100,,900", ",NEFT/X,500,,400", ",NEFT REV/X,,500,900"], opening: "1000", closing: "900")
        #expect(lost.unread.count == 2 && !lost.problems.isEmpty)
        let iso = try account(["2026-12-17,POS/KIOSK,100,,900"], opening: "1000", closing: "900")
        #expect(iso.rows.first?.candidate.eventAt == BankDate.noon(of: Fixture.date(17)) && iso.rows.count == 1)

        let huge = try account(["02/12/2026,A,50000000000000000,,1", "02/12/2026,B,50000000000000000,,1", "03/12/2026,C,200000000,,1"], opening: "1000", closing: "900")
        #expect(huge.rows.isEmpty && huge.unread.count == 3 && !huge.problems.isEmpty)
    }

    @Test("A debit card payment at a shop is a purchase, and money sent to a card is a repayment")
    func meanings() {
        let shop = StatementMeaning(details: "POS/DEBIT CARD PAYMENT/TESTX MART", reference: nil, isDebit: true, isCard: false)
        #expect(shop.kind == .purchase)
        for text in ["UPI/P2M/512345678901/DMRC SMART CARD/PAYMENT FROM PHONE", "UPI/P2M/512345678901/ARCHIES GIFT CARD/BILL PAYMENT"] {
            #expect(StatementMeaning(details: text, reference: nil, isDebit: true, isCard: false).kind == .purchase)
        }
        let transfer = StatementMeaning(details: "NEFT CR 0099", reference: nil, isDebit: false, isCard: true)
        #expect(transfer.kind == .cardRepayment && transfer.isUncertain)
    }

    @Test("A misread refund or card bill can be put right")
    func corrections() async throws {
        let store = try await store()
        let id = try await store.importStatement(try card([("15/12/2026", "BOOK SHOP", -300_00), ("16/12/2026", "SETTLEMENT 0099", 100_00)]), into: Fixture.card.id, now: Fixture.now)
        let credit = try #require(try await entries(store).first { $0.amountMinor > 0 })
        #expect(credit.kind == .refund)
        #expect(try await store.spending().confirmed == .inr(paise: 200_00))
        let undo = try await store.markAsCardBill(credit.id, now: Fixture.now).undo
        #expect(try await store.spending().confirmed == .inr(paise: 300_00))
        #expect(try await store.statementReports().first { $0.id == id }?.isVerified == true)
        _ = try await store.markAsRefund(credit.id, now: Fixture.now)
        #expect(try await store.spending().confirmed == .inr(paise: 200_00))
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(undo) }
    }

    // MARK: - One payment, one entry

    @Test("A card bill in an alert and on the bank statement is one payment", arguments: [true, false])
    func billByAlert(alertFirst: Bool) async throws {
        let store = try await store()
        let mail = alert("m1", -1_000_00, "CREDIT CARD PAYMENT", kind: .unresolved, account: Fixture.bank.id, at: Fixture.date(15, 9))
        if alertFirst { _ = try await store.ingest(mail, now: Fixture.now) }
        let id = try await store.importStatement(try account(["15/12/2026,CREDIT CARD PAYMENT,\"1,000.00\",,\"4,000.00\""], opening: "5,000.00", closing: "4,000.00"), into: Fixture.bank.id, now: Fixture.now)
        if !alertFirst { _ = try await store.ingest(mail, now: Fixture.now) }
        #expect(try await entries(store).map(\.kind) == [.cardRepayment])
        #expect(try await store.spending() == .zero)
        if alertFirst {
            // Without the statement it is an unidentified payment again.
            try await store.removeStatement(id, now: Fixture.now)
            #expect(try await entries(store).map(\.kind) == [.unresolved])
        }
    }

    @Test("A purchase typed in with a later day is still the one on the statement")
    func lateManualDay() async throws {
        let store = try await store()
        try await store.add(paise: 425_00, merchant: "Cafe Mocha", at: Fixture.date(16))
        try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA BENGALURU", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await entries(store).count == 1)
    }

    @Test("Counting only a part of a purchase doesn't make it another one")
    func ownShare() async throws {
        let store = try await store()
        guard case .created(let id) = try await store.ingest(alert("m1", -500_00, "CAFE MOCHA", at: Fixture.date(15, 13)), now: Fixture.now) else { Issue.record(); return }
        _ = try await store.update(id, with: EntryDraft(
            kind: .purchase, amount: .inr(paise: 250_00), merchantName: "CAFE MOCHA", categoryID: nil, accountID: Fixture.card.id,
            paymentMethod: .card, occurredAt: Fixture.date(15, 13)
        ), now: Fixture.now)
        let statement = try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA", -500_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await entries(store).map(\.amountMinor) == [-250_00])
        #expect(try await store.statementReports().first { $0.id == statement }?.problems == [.changedAmounts(paise: 250_00)])
    }

    @Test("A foreign purchase and its rupee row become one", arguments: [true, false])
    func foreign(alertFirst: Bool) async throws {
        let store = try await store()
        let mail = alert("m1", -20_00, "GITHUB INC", currency: "USD", at: Fixture.date(14, 13))
        let statement = try card([("15/12/2026", "GITHUB INC", -1_700_00)])
        if alertFirst { _ = try await store.ingest(mail, now: Fixture.now) }
        let id = try await store.importStatement(statement, into: Fixture.card.id, now: Fixture.now)
        if alertFirst {
            _ = try await store.answer(try #require(try await question(store)), isSame: true, now: Fixture.now)
        } else {
            _ = try await store.ingest(mail, now: Fixture.now)
            _ = try await store.mergeDuplicate(try #require(try await duplicate(store)).link.id, now: Fixture.now)
        }
        let entry = try #require(try await entries(store).first)
        #expect(try await entries(store).count == 1)
        #expect(entry.amount == .inr(paise: -1_700_00) && entry.originalAmountMinor == -20_00 && entry.originalCurrencyCode == "USD")
        #expect(try await store.spending().confirmed == .inr(paise: 1_700_00))
        try await store.removeStatement(id, now: Fixture.now)
        #expect(try await entries(store).map(\.amount) == [Money(minorUnits: -20_00, currencyCode: "USD")])
        #expect(try await entries(store).first?.originalAmountMinor == nil)
    }

    // MARK: - Review

    @Test("Two taps that looked like one are settled by a statement that lists both", arguments: [true, false])
    func twinTaps(trusted: Bool) async throws {
        let store = try await store()
        for minute in [0, 5] { _ = try await store.record(WalletLedgerTests.tap(at: Fixture.date(15, 13, minute)), now: Fixture.now) }
        #expect(try await duplicate(store) != nil)
        let id = try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA", -425_00), ("15/12/2026", "CAFE MOCHA", -425_00)], trusted: trusted), into: Fixture.card.id, now: Fixture.now)
        #expect(try await duplicate(store) == nil)
        if !trusted {
            let group = try #require(try await store.reviewItems().compactMap { if case .alertsToCheck(let group) = $0 { group } else { nil } }.first)
            #expect(group.rows.count == 2)
            _ = try await store.acceptAlerts(group.rows.map(\.id), now: Fixture.now)
        }
        #expect(try await store.sourceSummary(.wallet)?.toReview == 0)
        #expect(try await store.spending().confirmed == .inr(paise: 850_00))
        #expect(try await store.statementReports().first { $0.id == id }?.isVerified == true)
    }

    @Test("A possible duplicate that turns up later takes the check away")
    func laterDuplicate() async throws {
        let store = try await store()
        try await store.importStatement(try card([("28/12/2026", "MOCHA HOSPITALITY", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await store.statementReports().first?.isVerified == true)
        _ = try await store.ingest(alert("m1", -425_00, "CAFE MOCHA", at: Fixture.date(28, 13)), now: Fixture.now)
        #expect(try await store.statementReports().first?.problems == [.toReview(count: 1)])
        #expect(try await store.checkedPeriods().isEmpty)
    }

    @Test("Saying no to one bank debit leaves the card payment free for the right one")
    func secondTransfer() async throws {
        let store = try await store()
        try await store.importStatement(try card([("16/12/2026", "PAYMENT RECEIVED", 1_000_00)], opening: 1_000_00), into: Fixture.card.id, now: Fixture.now)
        try await store.importStatement(try account(["15/12/2026,NEFT 0099 LANDLORD,\"1,000.00\",,\"4,000.00\""], opening: "5,000.00", closing: "4,000.00"), into: Fixture.bank.id, now: Fixture.now)
        func pair() async throws -> ReviewItem.TransferPair? {
            try await store.reviewItems().compactMap { if case .possibleTransfer(let pair) = $0 { pair } else { nil } }.first
        }
        _ = try await store.answerTransfer(try #require(try await pair()).link.id, paidCard: false, now: Fixture.now)
        #expect(try await pair() == nil)
        try await store.importStatement(try StatementImportTests.read(Synthetic.axisAccount(
            period: "01/01/2027 to 31/01/2027", opening: "4,000.00", closing: "3,000.00", rows: ["01/01/2027,INTEREST,1.00,,\"3,999.00\""], extra: []
        )), into: Fixture.bank.id, now: Fixture.now)
        #expect(try await pair() == nil)
        _ = try await store.ingest(alert("m2", -1_000_00, "CREDIT CARD PAYMENT", kind: .unresolved, account: Fixture.bank.id, at: Fixture.date(16, 9)), now: Fixture.now)
        try await store.importStatement(try card([("02/01/2027", "BOOK SHOP", -10_00)], period: "01/01/2027 to 31/01/2027"), into: Fixture.card.id, now: Fixture.now)
        #expect(try await pair()?.bank.entry.merchantName == "CREDIT CARD PAYMENT")
    }

    // MARK: - Edits

    @Test("Undoing one of two overlapping imports keeps edits and deletions")
    func editsSurviveUndo() async throws {
        let store = try await store()
        let first = try await store.importStatement(try card([("10/12/2026", "CAFE MOCHA", -425_00), ("11/12/2026", "TEA STALL", -20_00)], period: "01/12/2026 to 15/12/2026"), into: Fixture.card.id, now: Fixture.now)
        let cafe = try #require(try await entries(store).first { $0.amountMinor == -425_00 })
        _ = try await store.categorize(cafe.id, as: SpendingCategory.shopping, scope: .justThisOne, now: Fixture.now)
        let tea = try #require(try await entries(store).first { $0.amountMinor == -20_00 })
        _ = try await store.delete(tea.id)
        for period in ["05/12/2026 to 31/12/2026", "08/12/2026 to 31/12/2026"] {
            try await store.importStatement(try card([("10/12/2026", "CAFE MOCHA", -425_00), ("11/12/2026", "TEA STALL", -20_00)], period: period), into: Fixture.card.id, now: Fixture.now)
        }
        try await store.removeStatement(first, now: Fixture.now)
        #expect(try await entries(store).map(\.id) == [cafe.id])
        #expect(try await store.entry(cafe.id).categoryID == SpendingCategory.shopping)
        #expect(try await store.entry(cafe.id).lifecycle == .posted)
        #expect(try await store.statementReports().map(\.problems) == [[.missingRows(count: 1)], [.missingRows(count: 1)]])
        // The last statement that lists it takes it along.
        for report in try await store.statementReports() { try await store.removeStatement(report.id, now: Fixture.now) }
        #expect(try await entries(store).isEmpty)
    }

    @Test("What the user typed outlives a later alert")
    func typedDetails() async throws {
        let store = try await store()
        let id = try await store.add(paise: 425_00, merchant: "Cafe Mocha", at: Fixture.date(15, 20))
        try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA BLR", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        _ = try await store.ingest(alert("m1", -425_00, "CAFE MOCHA BLR", at: Fixture.date(15, 13)), now: Fixture.now)
        let entry = try await store.entry(id)
        #expect(try await entries(store).count == 1)
        #expect(entry.merchantName == "Cafe Mocha" && entry.occurredAt == Fixture.date(15, 20))
    }

    @Test("Merging keeps the name the user gave the statement's record")
    func editsSurviveMerge() async throws {
        let store = try await store()
        try await store.importStatement(try card([("15/12/2026", "MOCHA HOSPITALITY", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        let posted = try #require(try await entries(store).first)
        _ = try await store.update(posted.id, with: EntryDraft(
            kind: .purchase, amount: .inr(paise: 425_00), merchantName: "Lunch with Asha", categoryID: nil, accountID: Fixture.card.id,
            paymentMethod: .card, occurredAt: posted.occurredAt
        ), now: Fixture.now)
        _ = try await store.record(WalletLedgerTests.tap(), now: Fixture.now)
        let undo = try await store.mergeDuplicate(try #require(try await duplicate(store)).link.id, now: Fixture.now).undo
        let merged = try #require(try await entries(store).first)
        #expect(try await entries(store).count == 1)
        #expect(merged.merchantName == "Lunch with Asha" && merged.occurredAt == Fixture.date(15, 13) && merged.lifecycle == .posted)
        #expect(try await store.detail(for: merged.id).overrides.contains(.merchant))
        try await store.undo(undo)
        #expect(try await entries(store).count == 2)
    }

    @Test("A typed amount gives way only when the user agrees to the settled one")
    func typedAmount() async throws {
        let store = try await store()
        _ = try await store.record(WalletLedgerTests.tap("t", nil), now: Fixture.now)
        let draft = try #require(try await store.reviewItems().compactMap { if case .draft(let draft) = $0 { draft } else { nil } }.first)
        try await store.complete(draft, amount: .inr(paise: 500_00), merchant: "Cafe Mocha", accountID: Fixture.card.id, now: Fixture.now)
        let id = try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA", -475_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await entries(store).map(\.amountMinor) == [-500_00])
        _ = try await store.answer(try #require(try await question(store)), isSame: true, now: Fixture.now)
        #expect(try await entries(store).map(\.amountMinor) == [-475_00])
        #expect(try await store.statementReports().first { $0.id == id }?.isVerified == true)
    }

    @Test("An old undo can't bring back a purchase whose import is gone")
    func staleUndo() async throws {
        let store = try await store()
        let id = try await store.importStatement(try card([("15/12/2026", "CAFE MOCHA", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        let deleted = try await store.delete(try #require(try await entries(store).first).id)
        try await store.removeStatement(id, now: Fixture.now)
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(deleted.undo) }
        #expect(try await entries(store).isEmpty)
    }

    @Test("Another bank's statement is refused, and other digits are pointed out")
    func wrongAccount() async throws {
        let store = try await store()
        let hsbc = try StatementImportTests.read(Synthetic.hsbcCard())
        await #expect(throws: StatementError.wrongBank(.hsbc)) { try await store.planStatement(hsbc, into: Fixture.card.id) }
        let other = Account(name: "Old Axis", kind: .creditCard, issuer: .axis, lastFour: "0000", createdAt: Fixture.date(1))
        try await store.saveAccount(other)
        let axis = try StatementImportTests.read(Synthetic.axisCard())
        #expect(try await store.planStatement(axis, into: other.id).hasOtherDigits)
        #expect(try await store.suggestedAccount(for: axis) == nil)
    }

    // MARK: - From the second review

    @Test("A card bill paid through a UPI app is no purchase, whichever comes first", arguments: [true, false])
    func billByUPI(alertFirst: Bool) async throws {
        let store = try await store()
        var mail = alert("m1", -1_000_00, "CRED CLUB", account: Fixture.bank.id, at: Fixture.date(15, 9))
        mail.referenceKind = .upi
        mail.referenceValue = "600000000009"
        if alertFirst { _ = try await store.ingest(mail, now: Fixture.now) }
        let id = try await store.importStatement(try account(["15/12/2026,UPI/P2M/600000000009/CRED CLUB/CREDIT CARD BILL,\"1,000.00\",,\"4,000.00\""], opening: "5,000.00", closing: "4,000.00"), into: Fixture.bank.id, now: Fixture.now)
        if !alertFirst { _ = try await store.ingest(mail, now: Fixture.now) }
        #expect(try await entries(store).map(\.kind) == [.cardRepayment])
        #expect(try await store.spending() == .zero)
        guard alertFirst else { return }
        try await store.removeStatement(id, now: Fixture.now)
        #expect(try await entries(store).map(\.kind) == [.purchase])
    }

    @Test("What the user called a transfer isn't counted again", arguments: [true, false])
    func ownTransfer(alertFirst: Bool) async throws {
        let store = try await store()
        let mail = alert("m1", -2_000_00, "TESTX WALLET LOAD", at: Fixture.date(15, 9))
        let statement = try card([("15/12/2026", "TESTX WALLET LOAD", -2_000_00)])
        if alertFirst { _ = try await store.ingest(mail, now: Fixture.now) } else { try await store.importStatement(statement, into: Fixture.card.id, now: Fixture.now) }
        _ = try await store.markAsOwnTransfer(try #require(try await entries(store).first).id, now: Fixture.now)
        if alertFirst { try await store.importStatement(statement, into: Fixture.card.id, now: Fixture.now) } else { _ = try await store.ingest(mail, now: Fixture.now) }
        #expect(try await entries(store).map(\.kind) == [.ownTransfer])
        #expect(try await store.spending() == .zero)
    }

    @Test("Through a gateway, whose name says little, it is asked about")
    func ownTransferByGateway() async throws {
        let store = try await store()
        try await store.importStatement(try card([("15/12/2026", "PAYTM WALLET LOAD", -2_000_00)]), into: Fixture.card.id, now: Fixture.now)
        _ = try await store.markAsOwnTransfer(try #require(try await entries(store).first).id, now: Fixture.now)
        _ = try await store.ingest(alert("m1", -2_000_00, "PAYTM WALLET LOAD", at: Fixture.date(15, 9)), now: Fixture.now)
        _ = try await store.mergeDuplicate(try #require(try await duplicate(store)).link.id, now: Fixture.now)
        #expect(try await entries(store).map(\.kind) == [.ownTransfer])
    }

    @Test("A wrongly joined card bill can be taken apart")
    func unlink() async throws {
        #expect(StatementMeaning(details: "DEBIT CARD PAYMENT TESTX MART", reference: nil, isDebit: true, isCard: false).kind != .cardRepayment)
        let store = try await store()
        try await store.importStatement(try card([("16/12/2026", "PAYMENT RECEIVED", 1_000_00)], opening: 1_000_00), into: Fixture.card.id, now: Fixture.now)
        try await store.importStatement(try account(["15/12/2026,CARD PAYMENT TESTX MART,\"1,000.00\",,\"4,000.00\""], opening: "5,000.00", closing: "4,000.00"), into: Fixture.bank.id, now: Fixture.now)
        #expect(try await store.export().links.map(\.kind) == [.transferCounterpart])
        let debit = try #require(try await entries(store).first { $0.amountMinor < 0 })
        #expect(try await store.detail(for: debit.id).row.canBecome(.purchase))
        let undo = try await store.markAsSpending(debit.id, categoryID: nil, now: Fixture.now).undo
        #expect(try await store.spending().confirmed == .inr(paise: 1_000_00))
        #expect(try await store.export().links.isEmpty)
        try await store.undo(undo)
        #expect(try await store.export().links.map(\.kind) == [.transferCounterpart])
    }

    @Test("Undoing a correction leaves the card payment with one bank debit")
    func undoneCorrection() async throws {
        let store = try await store()
        try await store.importStatement(try card([("16/12/2026", "PAYMENT RECEIVED", 1_000_00)], opening: 1_000_00), into: Fixture.card.id, now: Fixture.now)
        try await store.importStatement(try account([
            "15/12/2026,CREDIT CARD PAYMENT ONE,\"1,000.00\",,\"4,000.00\"", "15/12/2026,CREDIT CARD PAYMENT TWO,\"1,000.00\",,\"3,000.00\"",
        ], opening: "5,000.00", closing: "3,000.00"), into: Fixture.bank.id, now: Fixture.now)
        let before = try await store.export().links
        let link = try #require(before.first)
        #expect(before.count == 1)
        let undo = try await store.markAsSpending(link.fromEntryID, categoryID: nil, now: Fixture.now).undo
        #expect(try await store.export().links.map(\.fromEntryID) != [link.fromEntryID])
        try await store.undo(undo)
        #expect(try await store.export().links == before)
    }

    @Test("A statement's question follows a purchase into the one it was merged with")
    func mergedQuestion() async throws {
        let store = try await store()
        _ = try await store.ingest(alert("m1", -425_00, "MOCHA", at: Fixture.date(15, 9)), now: Fixture.now)
        _ = try await store.ingest(alert("m2", -425_00, "MOCHA", at: Fixture.date(15, 9, 5)), now: Fixture.now)
        try await store.importStatement(try card([("15/12/2026", "MOCHA HOSPITALITY 99 XYZ", -500_00)]), into: Fixture.card.id, now: Fixture.now)
        let pair = try #require(try await duplicate(store))
        func suggested() async throws -> [LedgerEntry.ID?] {
            try await store.writer.read { db in
                try LedgerEntry.ID?.fetchAll(db, sql: "SELECT suggestedEntryID FROM statementRow WHERE outcome = 'question'")
            }
        }
        // Point the question at the copy that is about to go.
        try await store.writer.write { [id = pair.other.id] db in
            try db.execute(sql: "UPDATE statementRow SET outcome = 'question', suggestedEntryID = ?", arguments: [id])
        }
        let undo = try await store.mergeDuplicate(pair.link.id, now: Fixture.now).undo
        #expect(try await suggested() == [pair.kept.id])
        try await store.undo(undo)
        #expect(try await suggested() == [pair.other.id])
    }

    @Test("A question about a debit goes away once the bank names it, and the two are joined")
    func namedLater() async throws {
        let store = try await store()
        _ = try await store.ingest(alert("m1", -1_000_00, "CREDIT CARD PAYMENT", kind: .unresolved, account: Fixture.bank.id, at: Fixture.date(15, 9)), now: Fixture.now)
        try await store.importStatement(try card([("16/12/2026", "PAYMENT RECEIVED", 1_000_00)], opening: 1_000_00), into: Fixture.card.id, now: Fixture.now)
        #expect(try await store.export().links.map(\.kind) == [.possibleTransfer])
        try await store.importStatement(try account(["15/12/2026,CREDIT CARD PAYMENT,\"1,000.00\",,\"4,000.00\""], opening: "5,000.00", closing: "4,000.00"), into: Fixture.bank.id, now: Fixture.now)
        #expect(try await store.export().links.map(\.kind) == [.transferCounterpart])
        #expect(try await entries(store).count == 2)
    }

    @Test("Typing in a purchase the statement already has takes the check away, up to its last day")
    func addedAgain() async throws {
        let store = try await store()
        try await store.importStatement(try card([("29/12/2026", "CAFE MOCHA", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        try await store.add(paise: 90_00, merchant: "Juice bar", at: Fixture.date(30))
        #expect(try await store.statementReports().first?.isVerified == true)
        try await store.add(paise: 425_00, merchant: "Cafe Mocha", at: Fixture.date(29, 20))
        #expect(try await store.statementReports().first?.problems == [.toReview(count: 1), .notOnStatement(count: 1)])
    }

    @Test("Merging keeps a transfer the user marked and a share they chose")
    func moreEditsSurviveMerge() async throws {
        let store = try await store()
        try await store.importStatement(try card([("15/12/2026", "MOCHA HOSPITALITY", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        _ = try await store.ingest(alert("m1", -425_00, "CAFE MOCHA", at: Fixture.date(15, 13)), now: Fixture.now)
        let posted = try #require(try await entries(store).first { $0.merchantName == "MOCHA HOSPITALITY" })
        _ = try await store.markAsOwnTransfer(posted.id, now: Fixture.now)
        _ = try await store.mergeDuplicate(try #require(try await duplicate(store)).link.id, now: Fixture.now)
        #expect(try await entries(store).map(\.kind) == [.ownTransfer])
        #expect(try await store.spending() == .zero)

        let other = try await self.store()
        try await other.importStatement(try card([("15/12/2026", "MOCHA HOSPITALITY", -500_00)]), into: Fixture.card.id, now: Fixture.now)
        _ = try await other.ingest(alert("m1", -500_00, "CAFE MOCHA", at: Fixture.date(15, 13)), now: Fixture.now)
        let mine = try #require(try await entries(other).first { $0.merchantName == "CAFE MOCHA" })
        _ = try await other.update(mine.id, with: EntryDraft(
            kind: .purchase, amount: .inr(paise: 250_00), merchantName: "CAFE MOCHA", categoryID: nil, accountID: Fixture.card.id,
            paymentMethod: .card, occurredAt: mine.occurredAt
        ), now: Fixture.now)
        _ = try await other.mergeDuplicate(try #require(try await duplicate(other)).link.id, now: Fixture.now)
        #expect(try await entries(other).map(\.amountMinor) == [-250_00])
    }

    @Test("Undoing an import keeps a purchase the user has filed")
    func filedPurchase() async throws {
        let store = try await store()
        _ = try await store.ingest(alert("m1", -300_00, "TESTX MART", kind: .unresolved, account: Fixture.bank.id, at: Fixture.date(15, 9)), now: Fixture.now)
        let id = try await store.importStatement(try account(["15/12/2026,POS/TESTX MART,300.00,,\"4,700.00\""], opening: "5,000.00", closing: "4,700.00"), into: Fixture.bank.id, now: Fixture.now)
        let entry = try #require(try await entries(store).first)
        #expect(entry.kind == .purchase)
        _ = try await store.categorize(entry.id, as: SpendingCategory.shopping, scope: .justThisOne, now: Fixture.now)
        try await store.removeStatement(id, now: Fixture.now)
        #expect(try await store.entry(entry.id).kind == .purchase)
        #expect(try await store.entry(entry.id).categoryID == SpendingCategory.shopping)
    }
}
