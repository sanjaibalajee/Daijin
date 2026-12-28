import Foundation
import Testing
@testable import DaijinCore

/// Every statement here is SYNTHETIC. See `SyntheticStatement`.
@Suite("Statements in the ledger")
struct StatementImportTests {
    typealias Synthetic = SyntheticStatement

    /// `trusted` stands in for a layout a real sample has proven.
    static func read(_ file: Data, trusted: Bool = true) throws -> StatementReadout {
        var readout = try StatementFile().read(file, password: nil, now: Fixture.now)
        if trusted { for index in readout.rows.indices { readout.rows[index].candidate.needsCheck = false } }
        return readout
    }

    /// A card statement with these rows and totals that agree with them.
    static func card(
        _ rows: [(String, String, Int)], opening: Int = 0, period: String = "01/12/2026 to 31/12/2026", trusted: Bool = true
    ) throws -> StatementReadout {
        func text(_ paise: Int) -> String { "\(paise / 100)." + String(format: "%02d", paise % 100) }
        func isPayment(_ row: (String, String, Int)) -> Bool { row.2 > 0 && row.1.hasPrefix("PAYMENT") }
        let spent = rows.filter { $0.2 < 0 }.reduce(0) { $0 - $1.2 }
        let paid = rows.filter(isPayment).reduce(0) { $0 + $1.2 }
        let back = rows.filter { $0.2 > 0 && !isPayment($0) }.reduce(0) { $0 + $1.2 }
        return try read(Synthetic.axisCard(
            period: period, opening: text(opening), closing: text(opening + spent - paid - back),
            purchases: text(spent), payments: text(paid), credits: text(back),
            rows: rows.map { "\($0.0),\($0.1),\(text(abs($0.2))),\($0.2 < 0 ? "Debit" : "Credit")" }
        ), trusted: trusted)
    }

    static func store() async throws -> LedgerStore {
        let store = try await LedgerStore.fixture()
        try await store.connectWallet(to: Fixture.card.id, now: Fixture.date(1))
        // The synthetic account statements are laid out like Axis ones.
        var bank = Fixture.bank
        bank.issuer = .axis
        try await store.saveAccount(bank)
        return store
    }

    private func spent(_ store: LedgerStore) async throws -> (known: Int64, awaiting: Int64) {
        let total = try await store.spending()
        return (total.confirmed.minorUnits, total.awaiting.minorUnits)
    }
    private func entries(_ store: LedgerStore) async throws -> [LedgerEntry] { try await store.export().entries }
    private func report(_ store: LedgerStore, _ id: String) async throws -> StatementReport {
        try #require(try await store.statementReports().first { $0.id == id })
    }
    private func questions(_ store: LedgerStore) async throws -> [StatementQuestion] {
        try await store.reviewItems().compactMap { if case .statementRow(let question) = $0 { question } else { nil } }
    }
    private func tap(_ amount: String = "₹425.00", _ merchant: String = "Cafe Mocha", at date: Date = Fixture.date(15, 13)) -> WalletTap {
        WalletLedgerTests.tap(UUID().uuidString, amount, merchant, at: date)
    }
    private func email(_ item: String, _ paise: Int64 = -425_00, _ merchant: String = "CAFE MOCHA", at date: Date = Fixture.date(15, 13, 1)) -> ObservationCandidate {
        ObservationCandidate(
            source: .email, transport: .gmail, sourceScope: "mail", sourceItemID: item, accountID: Fixture.card.id, amount: .inr(paise: paise),
            merchantText: merchant, status: .confirmed, eventAt: date, receivedAt: date, parserVersion: "test/1"
        )
    }

    // MARK: - The whole story

    /// ₹425 by tap, email and statement, a ₹100 refund and a ₹325 payment.
    @Test("One purchase in every order, less its refund, whatever is repaid", arguments: [
        [0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0],
    ], [false, true])
    func everyOrder(order: [Int], trusted: Bool) async throws {
        let store = try await Self.store()
        let statement = try Self.card([
            ("15/12/2026", "CAFE MOCHA BENGALURU", -425_00), ("18/12/2026", "REFUND CAFE MOCHA BENGALURU", 100_00),
            ("20/12/2026", "PAYMENT RECEIVED", 325_00),
        ], trusted: trusted)
        for step in order {
            switch step {
            case 0: try await store.record(tap(), now: Fixture.now)
            case 1: _ = try await store.ingest(email("m1"), now: Fixture.now)
            default: try await store.importStatement(statement, into: Fixture.card.id, now: Fixture.now)
            }
        }
        if !trusted {
            // One question for the new layout, not one for each row.
            let groups = try await store.reviewItems().compactMap { if case .alertsToCheck(let group) = $0 { group } else { nil } }
            #expect(groups.count == 1 && groups.first?.rows.count == 3)
            _ = try await store.acceptAlerts(groups.flatMap { $0.rows.map(\.id) }, now: Fixture.now)
        }

        let all = try await entries(store)
        #expect(all.count == 3)
        let purchase = try #require(all.first { $0.kind == .purchase })
        #expect(purchase.lifecycle == .posted && purchase.amount == .inr(paise: -425_00))
        #expect(purchase.merchantName == "Cafe Mocha" && purchase.paymentMethod == .applePay)
        #expect(purchase.occurredAt == Fixture.date(15, 13) && purchase.postedAt != nil)
        #expect(try await store.detail(for: purchase.id).observations.count == 3)
        #expect(try await spent(store) == (325_00, 0))
        #expect(all.first { $0.amountMinor == 325_00 }?.kind == .cardRepayment)
        let links = try await store.export().links
        #expect(links.map(\.kind) == [.refundOf] && links.first?.toEntryID == purchase.id)
        #expect(try await store.statementReports().map(\.problems) == [[]])
    }

    // MARK: - One to one

    @Test("Two real purchases of the same amount both survive, and each gets its row")
    func twins() async throws {
        let store = try await Self.store()
        _ = try await store.ingest(email("m1", at: Fixture.date(15, 9)), now: Fixture.now)
        _ = try await store.ingest(email("m2", at: Fixture.date(15, 18)), now: Fixture.now)
        let id = try await store.importStatement(try Self.card([
            ("15/12/2026", "CAFE MOCHA BENGALURU", -425_00), ("15/12/2026", "CAFE MOCHA BENGALURU", -425_00),
            ("16/12/2026", "CAFE MOCHA BENGALURU", -425_00),
        ]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await entries(store).count == 3)
        #expect(try await spent(store).known == 3 * 425_00)
        for entry in try await entries(store) {
            #expect(try await store.detail(for: entry.id).observations.count { $0.source == .statement } == 1)
        }
        #expect(try await report(store, id).isVerified)
    }

    @Test("A row keeps the user's edits, and adds the posted day and amount")
    func keepsEdits() async throws {
        let store = try await Self.store()
        let entry = try await store.add(paise: 425_00, merchant: "Cafe Mocha", category: SpendingCategory.cafes, at: Fixture.date(14, 20))
        try await store.importStatement(try Self.card([("16/12/2026", "CAFE MOCHA BENGALURU", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        let after = try await store.entry(entry)
        #expect(try await entries(store).count == 1)
        #expect(after.categoryID == SpendingCategory.cafes && after.occurredAt == Fixture.date(14, 20) && after.merchantName == "Cafe Mocha")
        #expect(after.lifecycle == .posted && after.postedAt == BankDate.noon(of: Fixture.date(16)))
    }

    @Test("An unlike shop with the same amount is a question, not a merge or a second purchase")
    func unlikeShop() async throws {
        let store = try await Self.store()
        let known = try await store.insertRaw(.purchase, .confirmed, amount: .inr(paise: -425_00), merchant: "Cafe Mocha")
        let id = try await store.importStatement(try Self.card([("16/12/2026", "MOCHA HOSPITALITY PVT", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        let question = try #require(try await questions(store).first)
        #expect(question.match?.id == known && !question.isOtherAmount)
        #expect(try await spent(store).known == 425_00)
        #expect(try await report(store, id).problems.contains(.toReview(count: 1)))

        let undo = try await store.answer(question, isSame: false, now: Fixture.now)
        #expect(try await spent(store).known == 850_00)
        try await store.undo(undo)
        #expect(try await questions(store) == [question])
        _ = try await store.answer(question, isSame: true, now: Fixture.now)
        #expect(try await spent(store).known == 425_00)
        #expect(try await entries(store).count == 1)
        #expect(try await report(store, id).isVerified)
    }

    @Test("A ₹500 hold that settles at ₹475 keeps both amounts", arguments: [true, false])
    func settledHold(tapFirst: Bool) async throws {
        let store = try await Self.store()
        let statement = try Self.card([("16/12/2026", "CAFE MOCHA BENGALURU", -475_00)])
        if tapFirst { try await store.record(tap("₹500.00"), now: Fixture.now) }
        let id = try await store.importStatement(statement, into: Fixture.card.id, now: Fixture.now)
        if tapFirst {
            let question = try #require(try await questions(store).first)
            #expect(question.isOtherAmount)
            // Nothing is counted twice while it waits.
            #expect(try await spent(store) == (0, 500_00))
            _ = try await store.answer(question, isSame: true, now: Fixture.now)
        } else {
            try await store.record(tap("₹500.00"), now: Fixture.now)
            let pair = try #require(try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }.first)
            _ = try await store.mergeDuplicate(pair.link.id, now: Fixture.now)
        }
        let entry = try #require(try await entries(store).first)
        #expect(try await entries(store).count == 1)
        #expect(entry.amount == .inr(paise: -475_00) && entry.lifecycle == .posted && entry.occurredAt == Fixture.date(15, 13))
        #expect(Set(try await store.detail(for: entry.id).observations.map(\.amountMinor)) == [-500_00, -475_00])
        #expect(try await report(store, id).isVerified)

        // Undoing the import brings the hold back.
        try await store.removeStatement(id, now: Fixture.now)
        #expect(try await entries(store).map(\.amountMinor) == [-500_00])
        #expect(try await entries(store).first?.lifecycle == .provisional)
    }

    @Test("A declined payment and a posted one of the same amount are two payments")
    func declined() async throws {
        let store = try await Self.store()
        let failed = try await store.insertRaw(.purchase, .failed, amount: .inr(paise: -425_00), merchant: "Cafe Mocha")
        try await store.importStatement(try Self.card([("15/12/2026", "CAFE MOCHA", -425_00)]), into: Fixture.card.id, now: Fixture.now)
        #expect(try await entries(store).count == 2)
        #expect(try await spent(store).known == 425_00)
        #expect(try await store.entry(failed).lifecycle == .failed)
    }

    // MARK: - Overlaps and undo

    @Test("The same file, or an overlapping one, adds nothing twice")
    func overlap() async throws {
        let store = try await Self.store()
        let first = try Self.card([("05/12/2026", "BOOK SHOP", -300_00), ("15/12/2026", "CAFE MOCHA", -425_00), ("15/12/2026", "CAFE MOCHA", -425_00)],
                                  period: "01/12/2026 to 15/12/2026")
        let firstID = try await store.importStatement(first, into: Fixture.card.id, now: Fixture.now)
        await #expect(throws: StatementError.alreadyImported(Fixture.now)) { try await store.importStatement(first, into: Fixture.card.id) }

        // The later file knows a third one, and words the first two differently.
        let second = try Self.card([("15/12/2026", "CAFE MOCHA BLR", -425_00), ("15/12/2026", "CAFE MOCHA BLR", -425_00), ("15/12/2026", "CAFE MOCHA BLR", -425_00), ("20/12/2026", "TEA STALL", -20_00)],
                                   opening: 300_00, period: "10/12/2026 to 31/12/2026")
        let plan = try await store.planStatement(second, into: Fixture.card.id)
        #expect(plan == StatementPlan(matched: 0, added: 2, covered: 2, toAsk: 0))
        #expect(try await store.statementReports().count == 1)
        let before = try await store.export().contents
        let secondID = try await store.importStatement(second, into: Fixture.card.id, now: Fixture.now)
        #expect(try await spent(store).known == 300_00 + 3 * 425_00 + 20_00)
        #expect(try await report(store, firstID).isVerified)
        #expect(try await report(store, secondID).isVerified)

        // Undoing the later one gives exactly what was there.
        try await store.removeStatement(secondID, now: Fixture.now)
        #expect(try await store.export().contents == before)

        // Undoing the earlier one leaves everything the later one lists.
        try await store.importStatement(second, into: Fixture.card.id, now: Fixture.now)
        try await store.removeStatement(firstID, now: Fixture.now)
        #expect(try await spent(store).known == 3 * 425_00 + 20_00)
        #expect(try await store.statementReports().map(\.problems) == [[]])
    }

    @Test("Undoing an import leaves the ledger as it was")
    func undoImport() async throws {
        let store = try await Self.store()
        try await store.record(tap(), now: Fixture.now)
        _ = try await store.ingest(email("m1"), now: Fixture.now)
        try await store.add(paise: 90_00, merchant: "Juice bar")
        func state() async throws -> [String] {
            try await entries(store).map { "\($0.id.rawValue)|\($0.lifecycle)|\($0.amountMinor)|\($0.merchantName)|\($0.occurredAt)|\(String(describing: $0.postedAt))|\($0.paymentMethod)" }
        }
        let before = try await state()
        let id = try await store.importStatement(try Self.read(Synthetic.axisCard()), into: Fixture.card.id, now: Fixture.now)
        #expect(try await state() != before)
        try await store.removeStatement(id, now: Fixture.now)
        #expect(try await state() == before)
        #expect(try await store.statementReports().isEmpty)
        // And it can be imported again.
        try await store.importStatement(try Self.read(Synthetic.axisCard()), into: Fixture.card.id, now: Fixture.now)
    }

    // MARK: - Repayments

    private static func cardAndBank(_ store: LedgerStore, bankFirst: Bool, note: String) async throws {
        let card = try card([("05/12/2026", "BOOK SHOP", -300_00), ("16/12/2026", "PAYMENT RECEIVED", 1_000_00)], opening: 1_000_00)
        let bank = try read(Synthetic.axisAccount(rows: [
            "02/12/2026,UPI/P2M/600000000003/TESTX CAFE/UPI,150.00,,\"4,850.00\"", "15/12/2026,\(note),\"1,000.00\",,\"3,850.00\"",
        ]))
        for isBank in bankFirst ? [true, false] : [false, true] {
            try await store.importStatement(isBank ? bank : card, into: isBank ? Fixture.bank.id : Fixture.card.id, now: Fixture.now)
        }
    }

    @Test("A card payment joins its bank debit and is never spending", arguments: [true, false])
    func repayment(bankFirst: Bool) async throws {
        let store = try await Self.store()
        try await Self.cardAndBank(store, bankFirst: bankFirst, note: "CREDIT CARD PAYMENT NETBANKING")
        #expect(try await spent(store).known == 450_00)
        let link = try #require(try await store.export().links.first)
        #expect(link.kind == .transferCounterpart && link.state == .accepted)
        #expect(try await store.entry(link.fromEntryID).accountID == Fixture.bank.id)
        #expect(try await store.entry(link.toEntryID).accountID == Fixture.card.id)
        #expect(try await store.statementReports().allSatisfy { $0.isVerified })
    }

    @Test("A bank debit without a name for it is asked about, and not counted meanwhile")
    func namelessRepayment() async throws {
        let store = try await Self.store()
        try await Self.cardAndBank(store, bankFirst: true, note: "NEFT 0099 BILLER")
        let items = try await store.reviewItems()
        let pair = try #require(items.compactMap { if case .possibleTransfer(let pair) = $0 { pair } else { nil } }.first)
        #expect(!items.contains { if case .unidentifiedPayment = $0 { true } else { false } })
        let undo = try await store.answerTransfer(pair.link.id, paidCard: true, now: Fixture.now)
        #expect(try await store.entry(pair.bank.id).kind == .cardRepayment)
        #expect(try await spent(store).known == 450_00)
        try await store.undo(undo)
        _ = try await store.answerTransfer(pair.link.id, paidCard: false, now: Fixture.now)
        // Then it is a payment to identify like any other.
        #expect(try await store.reviewItems().contains { if case .unidentifiedPayment(let row) = $0 { row.id == pair.bank.id } else { false } })
    }

    @Test("A repayment added by hand is the one on both statements")
    func manualRepayment() async throws {
        let store = try await Self.store()
        try await store.add(.cardRepayment, paise: 1_000_00, merchant: "Axis card", counterpart: Fixture.bank.id, at: Fixture.date(15, 10))
        try await Self.cardAndBank(store, bankFirst: false, note: "CREDIT CARD PAYMENT NETBANKING")
        #expect(try await entries(store).count { $0.kind == .cardRepayment } == 2)
        #expect(try await store.export().links.count == 1)
    }

    // MARK: - Verification

    @Test("A gap in the file blocks verification even when the ledger agrees")
    func incomplete() async throws {
        let store = try await Self.store()
        let bad = try Self.read(Synthetic.axisCard(extra: ["17/12/2026,KIOSK,bad,Debit"]))
        let id = try await store.importStatement(bad, into: Fixture.card.id, now: Fixture.now)
        #expect(try await !report(store, id).isVerified)
        #expect(try await store.checkedPeriods().isEmpty)
        // The balance is one paisa off.
        let off = try await Self.store()
        let offID = try await off.importStatement(try Self.read(Synthetic.axisCard(closing: "325.01")), into: Fixture.card.id, now: Fixture.now)
        #expect(try await report(off, offID).problems == [.unexplained(paise: -1)])
    }

    @Test("Changing the ledger afterwards takes the check away, and putting it back returns it")
    func laterChanges() async throws {
        let store = try await Self.store()
        let id = try await store.importStatement(try Self.read(Synthetic.axisCard()), into: Fixture.card.id, now: Fixture.now)
        let period = BankDate.date(year: 2026, month: 12, day: 1)!...BankDate.date(year: 2026, month: 12, day: 31)!
        #expect(try await store.checkedPeriods() == [Fixture.card.id: period])

        let purchase = try #require(try await entries(store).first { $0.kind == .purchase })
        let deleted = try await store.delete(purchase.id)
        #expect(try await report(store, id).problems == [.missingRows(count: 1)])
        #expect(try await store.checkedPeriods().isEmpty)
        try await store.undo(deleted.undo)
        #expect(try await report(store, id).isVerified)

        // Something the bank doesn't know, early enough to have been posted.
        try await store.add(paise: 50_00, merchant: "Juice bar", at: Fixture.date(10))
        #expect(try await report(store, id).problems == [.notOnStatement(count: 1)])
    }

    @Test("Two months in a row are one checked period, and a gap is not")
    func contiguous() async throws {
        let store = try await Self.store()
        func month(_ number: Int, opening: Int, days: Int) throws -> StatementReadout {
            try Self.card([("12/\(number)/2026", "BOOK SHOP", -100_00)], opening: opening, period: "01/\(number)/2026 to \(days)/\(number)/2026")
        }
        try await store.importStatement(try month(10, opening: 0, days: 31), into: Fixture.card.id, now: Fixture.now)
        let last = try await store.importStatement(try month(12, opening: 200_00, days: 31), into: Fixture.card.id, now: Fixture.now)
        func start() async throws -> Int { Fixture.calendar.component(.month, from: try #require(try await store.checkedPeriods()[Fixture.card.id]).lowerBound) }
        #expect(try await start() == 12)
        let middle = try await store.importStatement(try month(11, opening: 100_00, days: 30), into: Fixture.card.id, now: Fixture.now)
        #expect(try await start() == 10)
        // A statement that doesn't start where the last one ended is not checked.
        try await store.removeStatement(middle, now: Fixture.now)
        try await store.importStatement(try month(11, opening: 90_00, days: 30), into: Fixture.card.id, now: Fixture.now)
        #expect(try await report(store, last).problems == [.startsElsewhere(paise: -10_00)])
    }

    @Test("A statement goes to an account of its kind, and never into the demo")
    func wrongPlace() async throws {
        let store = try await LedgerStore.fixture()
        let readout = try Self.read(Synthetic.axisCard())
        await #expect(throws: StatementError.wrongAccountKind(needsCard: true)) { try await store.importStatement(readout, into: Fixture.bank.id) }
        let demo = try await LedgerStore.fixture(kind: .demo)
        await #expect(throws: LedgerError.wrongLedgerKind) { try await demo.importStatement(readout, into: Fixture.card.id) }
        try await store.importStatement(readout, into: Fixture.card.id)
        for entry in try await entries(store) { _ = try await store.delete(entry.id) }
        await #expect(throws: LedgerError.accountHasStatements) { try await store.deleteAccount(Fixture.card.id) }
    }

    @Test("Nothing kept from a file names the file, the person or the card")
    func keepsLittle() async throws {
        let store = try await Self.store()
        try await store.importStatement(try Self.read(Synthetic.axisCard()), into: Fixture.card.id, now: Fixture.now)
        let export = String(decoding: try JSONEncoder().encode(try await store.export()), as: UTF8.self)
        #expect(!export.contains("XXXX") && !export.showsNumber("1234"))
    }
}
