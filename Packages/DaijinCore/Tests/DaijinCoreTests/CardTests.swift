import Foundation
import Testing
@testable import DaijinCore

/// Bank wording with invented numbers, names and amounts.
private enum CardMail {
    static let axisStatementSubject = "Your Axis Bank Select Credit Card Statement ending XX21 - December 2026"
    static func axisStatement(total: String = "12400.5 Dr", minimum: String = "248 Dr", due: String = "05/01/2027") -> String {
        """
        Dear Customer, Please find enclosed your credit card statement for DECEMBER 2026.
        Total Amount Due INR
        Minimum Amount Due (INR)
        Payment Due Date (DD-MM-YYYY)
        \(total)
        \(minimum)
        \(due)
        How do I access my statement? Interest will be applicable if your total amount due is not paid on or before the due date.
        """
    }
    static func hsbcReminder(total: String = "8,250.75", due: String = "22-DEC-2026") -> String {
        "Dear Customer, This is a reminder that payment is due on your HSBC Credit Card ending with 9876 by \(due). "
            + "Total amount due: INR \(total) Minimum amount due: INR 100.00 If you've already made your payment, kindly ignore this mail."
    }
    static func hsbcPosted(_ amount: String = "8,250.75", day: String = "10-DEC-2026") -> String {
        "We're pleased to confirm that your payment of INR \(amount) for your HSBC Credit Card ending 9876 was successfully posted to your card account on \(day). Thank you."
    }
    static func hsbcCredits(_ amount: String = "8,250.75", day: String = "11/12/2026") -> String {
        "We have received credits of ₹ \(amount) on your HSBC credit card ending with 9876 on \(day). The amount has been adjusted against your outstanding balance. Kindly make the remaining payment of ₹ 60.57 within timeline to avoid any finance charges."
    }
    static func hsbcUse(_ amount: String, day: Int, available: String, due: String) -> String {
        "Your HSBC Credit Card xx9876 was used for a transaction of INR \(amount) at BOOK CLUB on \(day)/12/26. Available limit: INR \(available) Amount due: INR \(due) If you did not make this transaction, please contact us."
    }
    static func axisUse(_ amount: String, day: Int, available: String, limit: String, card: String = "XX4321", at hour: Int = 13) -> String {
        """
        Transaction Amount: INR \(amount)
        Merchant Name: CAFE MOCHA
        Axis Bank Credit Card No. \(card)
        Date & Time: \(day)-12-2026, \(hour):05:22 IST
        Available Limit*: INR \(available)
        Total Credit Limit*: INR \(limit)
        *The information above includes the available and total credit limit across all your Axis Bank credit cards.
        """
    }
    static func axisDebit(_ amount: String, day: Int, by info: String) -> String {
        "We wish to inform you that your A/c no. XX9001 has been debited with INR \(amount) on \(day)-12-2026 10:10:41 IST by \(info). To check your available balance, please click here."
    }
    static func axisCredit(_ amount: String, day: Int, from name: String = "ASHA RAO") -> String {
        "Amount Credited: INR \(amount)\nAccount Number: XX9001\nDate & Time: \(day)-12-26, 10:00:00 IST\nTransaction Info: UPI/P2A/512345678901/\(name)/SBIN/UPI\nFeel free to connect with us for any clarification."
    }
}

/// "Now" is Wednesday 16 December 2026, 6 in the evening. See `Fixture`.
@Suite("Cards: limits, bills, repayments and money in")
struct CardTests {
    private static let scope = "google-1"
    private let axis = Account(id: .init("axis"), name: "Axis", kind: .creditCard, issuer: .axis, lastFour: "4321", createdAt: Fixture.date(1, month: 11))
    private let hsbc = Account(id: .init("hsbc"), name: "HSBC", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.date(2, month: 11))
    private let bank = Account(id: .init("axis-bank"), name: "Axis bank", kind: .bank, issuer: .axis, lastFour: "9001", createdAt: Fixture.date(3, month: 11))

    private func ledger(with accounts: [Account]? = nil) async throws -> LedgerStore {
        let store = try LedgerStore.inMemory(now: Fixture.now)
        for account in accounts ?? [axis, hsbc, bank] { try await store.saveAccount(account) }
        return store
    }

    private func mail(
        _ body: String, _ id: String, _ issuer: Account.Issuer = .axis, subject: String = "Alert", at date: Date, signed: Bool = true
    ) -> GmailMessage {
        GmailMessage(
            scripted: id, from: issuer == .axis ? SyntheticMail.axisSender : SyntheticMail.hsbcSender, subject: subject,
            authentication: !signed ? "mx.google.com; dkim=none" : issuer == .axis ? SyntheticMail.axisPass : SyntheticMail.hsbcPass,
            plain: body, receivedAt: date
        )
    }

    @discardableResult
    private func receive(_ mails: [GmailMessage], in store: LedgerStore, now: Date = Fixture.now) async throws -> GmailImporter {
        let gmail = ScriptedGmail(account: GmailAccount(id: Self.scope, email: "me@example.com"), messages: mails)
        if try await store.sourceConnection(.email) == nil {
            try await store.connectSource(.email, scope: Self.scope, label: "me@example.com", now: Fixture.now)
        }
        let importer = GmailImporter(store: store, client: gmail, accountID: Self.scope, now: { now }, pause: { _ in })
        try await importer.refresh()
        return importer
    }

    private func bills(_ store: LedgerStore) async throws -> [BillProposal] {
        try await store.reviewItems().compactMap { if case .cardBill(let proposal) = $0 { proposal } else { nil } }
    }
    private func limits(_ store: LedgerStore) async throws -> [LimitProposal] {
        try await store.reviewItems().compactMap { if case .cardLimit(let proposal) = $0 { proposal } else { nil } }
    }
    private func standing(_ card: Account, _ store: LedgerStore) async throws -> CardStanding {
        try #require(try await store.cardStandings().first { $0.id == card.id })
    }
    private func agree(_ proposal: BillProposal, _ store: LedgerStore, card: Account? = nil) async throws -> LedgerUndo {
        try await store.saveBill(
            BillDraft(
                accountID: try #require(card?.id ?? proposal.card?.id), total: proposal.bill.total, minimum: proposal.bill.minimum,
                due: proposal.bill.dueAt, issued: proposal.bill.issuedAt, calendar: Fixture.calendar
            ),
            replacing: proposal.bill.id, alongWith: proposal.earlier.map(\.id), now: Fixture.now
        )
    }

    // MARK: - Reading

    private func read(_ body: String, _ issuer: Account.Issuer = .axis, subject: String = "Alert", at date: Date = Fixture.date(16, 9)) -> EmailReading {
        BankEmailReader().read(BankEmail(
            mailbox: Self.scope, messageID: "m", sender: issuer == .axis ? SyntheticMail.axisSender : SyntheticMail.hsbcSender, subject: subject,
            authentication: nil, plainText: body, html: nil, receivedAt: date
        ))
    }

    @Test("A statement and a reminder are read as bills, with only what they print")
    func readsBills() throws {
        guard case .bill(let statement) = read(CardMail.axisStatement(), subject: CardMail.axisStatementSubject),
              case .bill(let reminder) = read(CardMail.hsbcReminder(), .hsbc) else { Issue.record(); return }
        #expect(statement.total == .inr(paise: 12_400_50) && statement.minimum == .inr(paise: 248_00))
        #expect(statement.dueAt == BankDate.date(year: 2027, month: 1, day: 5) && statement.issuedAt == Fixture.date(16, 0))
        #expect(statement.hint == AccountHint(issuer: .axis, instrument: .card, digits: "21"))
        #expect(reminder.total == .inr(paise: 8_250_75) && reminder.minimum == .inr(paise: 100_00) && reminder.issuedAt == nil)
        #expect(reminder.dueAt == Fixture.date(22, 0) && reminder.hint.digits == "9876")
    }

    @Test("A bill the user pastes is read as one, not thrown away")
    func readsPastedBills() throws {
        guard case .bill(let reminder) = BankPaste.read("HSBC Credit Card\n" + CardMail.hsbcReminder(), now: Fixture.now) else { Issue.record(); return }
        #expect(reminder.total == .inr(paise: 8_250_75) && reminder.dueAt == Fixture.date(22, 0))
    }

    @Test("Nothing to pay, money owed to the user, and a date that can't be right are no bills", arguments: [
        CardMail.axisStatement(total: "0", minimum: "0"), CardMail.axisStatement(total: "350.00 Cr", minimum: "0"),
        CardMail.axisStatement(due: "05/11/2027"), CardMail.axisStatement(due: "45/01/2027"), CardMail.axisStatement(minimum: "99999 Dr"),
    ])
    func noBill(body: String) {
        #expect(read(body, subject: CardMail.axisStatementSubject) == .ignored(.statement))
    }

    @Test("An alert keeps the bank's own figures about the card")
    func figures() throws {
        func figures(_ reading: AlertReading) throws -> CardFigures? {
            guard case .payment(let candidate) = reading else { Issue.record("\(reading)"); return nil }
            return candidate.cardFigures
        }
        #expect(try figures(read(CardMail.axisUse("425.00", day: 15, available: "90,000.00", limit: "1,00,000.00")))
            == CardFigures(availableMinor: 90_000_00, limitMinor: 1_00_000_00))
        #expect(try figures(read(CardMail.hsbcUse("612.40", day: 15, available: "163042.11", due: "36957.89"), .hsbc))
            == CardFigures(availableMinor: 1_63_042_11, owedMinor: 36_957_89))
        #expect(try figures(read("the transaction of INR 1,850.00 on your Card no. XX4321 has declined due to insufficient balance. Available limit (INR): 1,200.00."))
            == CardFigures(availableMinor: 1_200_00))
        #expect(try figures(read(CardMail.axisDebit("500.00", day: 15, by: "UPI/P2M/512345678901/SHOP"))) == nil)
        #expect(CardFigures(availableMinor: 1_63_042_11, owedMinor: 36_957_89).wholeLimit == .inr(paise: 2_00_000_00))
        #expect(CardFigures(availableMinor: 5_00).wholeLimit == nil)
    }

    // MARK: - Bills

    @Test("A bill is only a suggestion until the user agrees, and undo makes it one again")
    func billNeedsTheUser() async throws {
        let store = try await ledger()
        try await receive([mail(CardMail.axisStatement(), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9))], in: store)
        let proposal = try #require(try await bills(store).first)
        #expect(proposal.card?.id == axis.id && proposal.bill.total == .inr(paise: 12_400_50))
        #expect(try await standing(axis, store).bill == nil)
        #expect(try await store.entryCount() == 0)

        let undo = try await agree(proposal, store)
        #expect(try await bills(store).isEmpty)
        let bill = try #require(try await standing(axis, store).bill)
        #expect(bill.remaining == .inr(paise: 12_400_50) && !bill.isPaid && bill.daysLeft(now: Fixture.now) == 20)
        try await store.undo(undo)
        #expect(try await bills(store) == [proposal])
        #expect(try await standing(axis, store).bill == nil)
    }

    @Test("Several emails about one bill make one, and what the user said about it stays", arguments: [true, false])
    func oneBill(isKept: Bool) async throws {
        let store = try await ledger()
        let first = mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9)), second = mail(CardMail.hsbcReminder(total: "4,000.00"), "r2", .hsbc, at: Fixture.date(14, 9))
        try await receive([first, second], in: store)
        let proposal = try #require(try await bills(store).first)
        // Before the user agreed to any, the newest email knows best.
        #expect(try await bills(store).count == 1 && proposal.earlier.isEmpty && proposal.bill.total == .inr(paise: 4_000_00))
        if isKept { _ = try await agree(proposal, store) } else { _ = try await store.dismissBills([proposal.bill.id]) }

        try await receive([first, second, mail(CardMail.hsbcReminder(total: "1.00"), "r3", .hsbc, at: Fixture.date(15, 9))], in: store)
        #expect(try await bills(store).isEmpty)
        #expect(try await standing(hsbc, store).bill?.bill.total == (isKept ? .inr(paise: 4_000_00) : nil))
    }

    @Test("Older bills of a card come with the newest as one question")
    func olderBills() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisStatement(total: "900.00 Dr", minimum: "100 Dr", due: "05/12/2026"), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9, month: 11)),
            mail(CardMail.axisStatement(), "s2", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9)),
        ], in: store)
        let proposals = try await bills(store)
        #expect(proposals.count == 1 && proposals.first?.earlier.map(\.total) == [.inr(paise: 900_00)])
        _ = try await agree(try #require(proposals.first), store)
        #expect(try await bills(store).isEmpty)
        #expect(try await store.cardReport(for: axis.id, now: Fixture.now, calendar: Fixture.calendar).earlierBills.map(\.bill.total) == [.inr(paise: 900_00)])
    }

    @Test("A bill for a card Daijin doesn't know waits for the user to say which, and the next one doesn't")
    func unknownCard() async throws {
        var plain = axis, other = axis
        plain.lastFour = nil
        other = Account(id: .init("other"), name: "Second Axis", kind: .creditCard, issuer: .axis, createdAt: Fixture.date(4, month: 11))
        let store = try await ledger(with: [plain, other])
        let first = mail(CardMail.axisStatement(total: "900.00 Dr", minimum: "100 Dr", due: "05/12/2026"), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9, month: 11))
        try await receive([first], in: store)
        let proposal = try #require(try await bills(store).first)
        #expect(proposal.card == nil)
        _ = try await agree(proposal, store, card: other)
        #expect(try await standing(other, store).bill?.bill.total == .inr(paise: 900_00))
        try await receive([first, mail(CardMail.axisStatement(), "s2", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9))], in: store)
        #expect(try await bills(store).first?.card?.id == other.id)
    }

    @Test("Undoing a bill also forgets which card its number was")
    func undoForgetsTheNumber() async throws {
        var plain = hsbc
        plain.lastFour = nil
        let store = try await ledger(with: [plain])
        try await receive([
            mail(CardMail.hsbcUse("612.40", day: 15, available: "163042.11", due: "36957.89"), "h1", .hsbc, at: Fixture.date(15, 13)),
            mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9)),
        ], in: store)
        let before = try await store.export().contents
        let undo = try await agree(try #require(try await bills(store).first), store, card: plain)
        #expect(try await standing(plain, store).bill != nil)
        // The payment has its own question, which this undo couldn't take back.
        #expect(try await store.heldObservations().count == 1)
        try await store.undo(undo)
        #expect(try await store.export().contents == before)
        #expect(try await bills(store).first?.card == nil)
    }

    @Test("Moving a saved bill to the right card corrects whose number it was")
    func correctedLater() async throws {
        var plain = hsbc
        plain.lastFour = nil
        let other = Account(id: .init("other"), name: "Second HSBC", kind: .creditCard, issuer: .hsbc, createdAt: Fixture.date(4, month: 11))
        let store = try await ledger(with: [plain, other])
        try await receive([mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9))], in: store)
        _ = try await agree(try #require(try await bills(store).first), store, card: plain)
        let saved = try #require(try await standing(plain, store).bill?.bill)
        _ = try await store.saveBill(BillDraft(accountID: other.id, total: saved.total, minimum: saved.minimum, due: saved.dueAt, issued: nil, calendar: Fixture.calendar), replacing: saved.id, now: Fixture.now)
        #expect(try await store.sourceSummary(.email)?.bindings.map(\.accountID) == [other.id])
    }

    @Test("Correcting the card Daijin suggested moves the older bills too, and is remembered")
    func correctedCard() async throws {
        let other = Account(id: .init("other"), name: "Second Axis", kind: .creditCard, issuer: .axis, createdAt: Fixture.date(4, month: 11))
        let store = try await ledger(with: [axis, other])
        let mails = [
            mail(CardMail.axisStatement(total: "800.00 Dr", minimum: "100 Dr", due: "05/11/2026"), "s0", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9, month: 10)),
            mail(CardMail.axisStatement(total: "900.00 Dr", minimum: "100 Dr", due: "05/12/2026"), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9, month: 11)),
            mail(CardMail.axisStatement(), "s2", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9)),
        ]
        let importer = try await receive(Array(mails[0...1]), in: store, now: Fixture.date(20, month: 11))
        try await importer.readEarlier()
        let proposal = try #require(try await bills(store).first)
        #expect(proposal.card?.id == axis.id && proposal.earlier.count == 1)
        _ = try await agree(proposal, store, card: other)
        #expect(try await standing(axis, store).bill == nil)
        #expect(try await store.export().cardBills.map(\.accountID) == [other.id, other.id])
        try await receive(mails, in: store)
        #expect(try await bills(store).first?.card?.id == other.id)
    }

    @Test("Adding the card's digits later gives it the bill that waited")
    func digitsLater() async throws {
        var plain = axis
        plain.lastFour = nil
        let store = try await ledger(with: [plain])
        try await receive([mail(CardMail.axisStatement(), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9))], in: store)
        #expect(try await bills(store).first?.card == nil)
        try await store.saveAccount(axis)
        #expect(try await bills(store).first?.card?.id == axis.id)
    }

    @Test("A typed bill has to make sense, and one card has one bill per day")
    func typedBill() async throws {
        let store = try await ledger()
        func draft(_ total: Int64, minimum: Int64? = nil, card: Account? = nil) -> BillDraft {
            BillDraft(accountID: (card ?? hsbc).id, total: .inr(paise: total), minimum: minimum.map(Money.inr(paise:)), due: Fixture.date(22), issued: nil, calendar: Fixture.calendar)
        }
        await #expect(throws: LedgerError.amountMustBePositive) { try await store.saveBill(draft(0)) }
        await #expect(throws: LedgerError.minimumAboveBill) { try await store.saveBill(draft(100, minimum: 200)) }
        await #expect(throws: LedgerError.repaymentNeedsCard) { try await store.saveBill(draft(100, card: bank)) }
        _ = try await store.saveBill(draft(500_00), now: Fixture.now)
        _ = try await store.saveBill(draft(700_00), now: Fixture.now)
        #expect(try await store.export().cardBills.map(\.totalMinor) == [700_00])
    }

    // MARK: - Paid

    @Test("The card's word and the bank's word about one repayment are one, in either order", arguments: [true, false])
    func bothSides(cardFirst: Bool) async throws {
        let store = try await ledger()
        let posted = mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20))
        let debit = mail(CardMail.axisDebit("8250.75", day: 9, by: "CreditCard Payment XX 9876"), "d1", at: Fixture.date(9, 10, 12))
        try await receive([cardFirst ? posted : debit], in: store, now: Fixture.date(10, 21))
        try await receive([posted, debit], in: store)
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 8_250_75), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.now)

        let export = try await store.export()
        #expect(export.entries.count == 2 && export.entries.allSatisfy { $0.kind == .cardRepayment && $0.lifecycle == .confirmed })
        #expect(export.links.map(\.kind) == [.transferCounterpart])
        let bill = try #require(try await standing(hsbc, store).bill)
        #expect(bill.isPaid && bill.paid == .inr(paise: 8_250_75) && bill.payments.count == 1)
        let report = try await store.spendingReport(for: SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar), now: Fixture.now, calendar: Fixture.calendar)
        #expect(report.total == .zero && report.flow.cardBills == .inr(paise: 8_250_75))
    }

    @Test("Paid in parts, by a bank that names the card, and never by another card's payment")
    func partlyPaid() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisStatement(total: "1000.00 Dr", minimum: "100 Dr", due: "22/12/2026"), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(2, 9)),
            mail(CardMail.axisDebit("400.00", day: 5, by: "CreditCard Payment XX 4321"), "d1", at: Fixture.date(5, 10, 12)),
            mail(CardMail.axisDebit("77.00", day: 6, by: "CreditCard Payment XX 1111"), "d2", at: Fixture.date(6, 10, 12)),
            // Before the statement, so it paid the bill before.
            mail(CardMail.axisDebit("55.00", day: 1, by: "CreditCard Payment XX 4321"), "d3", at: Fixture.date(1, 10, 12)),
        ], in: store)
        _ = try await agree(try #require(try await bills(store).first), store)
        let bill = try #require(try await standing(axis, store).bill)
        #expect(bill.isPartlyPaid && bill.paid == .inr(paise: 400_00) && bill.remaining == .inr(paise: 600_00))
    }

    @Test("A payment through an app is asked about, and pays the bill once the user agrees")
    func paidThroughAnApp() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20)),
            mail(CardMail.axisDebit("8250.75", day: 10, by: "UPI/P2M/512345678901/CRED Club"), "d1", at: Fixture.date(10, 10, 12)),
        ], in: store)
        let pairs = try await store.reviewItems().compactMap { if case .possibleTransfer(let pair) = $0 { pair } else { nil } }
        #expect(pairs.count == 1)
        _ = try await store.answerTransfer(try #require(pairs.first).link.id, paidCard: true)
        #expect(try await store.spending() == .zero)
    }

    @Test("A bank that names one card never pays another that got the same amount")
    func namedCard() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisDebit("5000.00", day: 10, by: "CreditCard Payment XX 4321"), "d1", at: Fixture.date(10, 10, 12)),
            mail(CardMail.hsbcPosted("5,000.00"), "p1", .hsbc, at: Fixture.date(10, 20)),
        ], in: store)
        for card in [axis, hsbc] {
            _ = try await store.saveBill(BillDraft(accountID: card.id, total: .inr(paise: 5_000_00), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.now)
        }
        #expect(try await store.export().links.isEmpty)
        #expect(try await standing(axis, store).bill?.payments.map(\.entry.accountID) == [bank.id])
        #expect(try await standing(hsbc, store).bill?.payments.map(\.entry.accountID) == [hsbc.id])
    }

    @Test("A bank's payment to a card Daijin doesn't have never stands for another's")
    func unknownNamedCard() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisDebit("5000.00", day: 9, by: "CreditCard Payment XX 9876"), "d1", at: Fixture.date(9, 10, 12)),
            mail(CardMail.axisDebit("5000.00", day: 10, by: "CreditCard Payment XX 1111"), "d2", at: Fixture.date(10, 10, 12)),
            mail(CardMail.hsbcPosted("5,000.00"), "p1", .hsbc, at: Fixture.date(10, 20)),
        ], in: store)
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 5_000_00), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.now)
        #expect(try await standing(hsbc, store).bill?.paid == .inr(paise: 5_000_00))
        #expect(try await store.export().links.count == 1)
    }

    @Test("One side the bank vouches for is enough, whatever the other side is", arguments: [true, false])
    func oneSideIsCertain(cardIsSigned: Bool) async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20), signed: cardIsSigned),
            mail(CardMail.axisDebit("8250.75", day: 9, by: "CreditCard Payment XX 9876"), "d1", at: Fixture.date(9, 10, 12), signed: !cardIsSigned),
        ], in: store)
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 8_250_75), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.now)
        #expect(try await store.export().links.map(\.kind) == [.transferCounterpart])
        let bill = try #require(try await standing(hsbc, store).bill)
        #expect(bill.isPaid && bill.paid == .inr(paise: 8_250_75))
        let report = try await store.spendingReport(for: SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar), now: Fixture.now, calendar: Fixture.calendar)
        #expect(report.flow.cardBills == .inr(paise: 8_250_75))
    }

    @Test("Two payments that may be one count once until the user says")
    func openDuplicate() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisDebit("400.00", day: 9, by: "CreditCard Payment XX 4321"), "d1", at: Fixture.date(9, 10, 12)),
            mail(CardMail.axisDebit("400.00", day: 12, by: "CreditCard Payment XX 4321"), "d2", at: Fixture.date(12, 10, 12)),
        ], in: store)
        _ = try await store.saveBill(BillDraft(accountID: axis.id, total: .inr(paise: 800_00), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.now)
        #expect(try await standing(axis, store).bill?.isPaid == true)
        let ids = try await store.export().entries.map(\.id)
        try await store.writer.write { db in
            try EntryLink(kind: .possibleDuplicate, from: ids[0], to: ids[1], state: .open, createdAt: Fixture.now).insert(db)
        }
        #expect(try await standing(axis, store).bill?.paid == .inr(paise: 400_00))
    }

    @Test("A bill paid late doesn't pay part of the next one")
    func paidLate() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.hsbcReminder(due: "22-NOV-2026"), "r1", .hsbc, at: Fixture.date(12, 9, month: 11)),
            mail(CardMail.hsbcPosted(day: "01-DEC-2026"), "p1", .hsbc, at: Fixture.date(1, 20)),
            mail(CardMail.hsbcReminder(total: "4,000.00"), "r2", .hsbc, at: Fixture.date(12, 9)),
        ], in: store)
        _ = try await agree(try #require(try await bills(store).first), store)
        let report = try await store.cardReport(for: hsbc.id, now: Fixture.now, calendar: Fixture.calendar)
        #expect(report.standing.bill?.paid == .zero && report.standing.bill?.remaining == .inr(paise: 4_000_00))
        #expect(report.earlierBills.map(\.isPaid) == [true])
    }

    // MARK: - Overdue

    /// The bill of 22 November, unpaid, seen on 16 December.
    private func overdue() async throws -> (LedgerStore, BillStatus) {
        let store = try await ledger()
        _ = try await store.saveBill(
            BillDraft(accountID: hsbc.id, total: .inr(paise: 900_00), minimum: nil, due: Fixture.date(22, month: 11), issued: nil, calendar: Fixture.calendar),
            now: Fixture.now
        )
        return (store, try #require(try await standing(hsbc, store).bill))
    }

    @Test("An overdue bill leaves Money once it is put away, and stays unpaid on its card")
    func putAway() async throws {
        let (store, bill) = try await overdue()
        #expect(bill.isOnMoney(now: Fixture.now))
        let undo = try await store.putAwayBill(bill.id, now: Fixture.now)
        let after = try #require(try await standing(hsbc, store).bill)
        #expect(!after.isOnMoney(now: Fixture.now) && !after.isPaid && after.remaining == bill.remaining)
        // A bill that is still to come always shows.
        #expect(after.isOnMoney(now: Fixture.date(20, month: 11)))
        try await store.undo(undo)
        #expect(try await standing(hsbc, store).bill?.isOnMoney(now: Fixture.now) == true)
    }

    @Test("An overdue bill leaves Money by itself with the next statement, agreed to or not, and once it is paid", arguments: [true, false])
    func overdueGoes(byStatement: Bool) async throws {
        let (store, bill) = try await overdue()
        if byStatement {
            try await receive([mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9))], in: store)
            #expect(try await bills(store).count == 1)
        } else {
            _ = try await store.add(EntryDraft(
                kind: .cardRepayment, amount: bill.remaining, accountID: hsbc.id, paymentMethod: .bankTransfer, occurredAt: bill.paymentDate(now: Fixture.now)
            ), now: Fixture.now)
        }
        let after = try #require(try await standing(hsbc, store).bill)
        #expect(after.id == bill.id && after.isPaid == !byStatement)
        #expect(!after.isOnMoney(now: Fixture.now))
    }

    @Test("A next statement the user said no to leaves the overdue bill on Money")
    func overdueStaysWhenTheNextIsRefused() async throws {
        let (store, bill) = try await overdue()
        try await receive([mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9))], in: store)
        let next = try #require(try await bills(store).first)
        let undo = try await store.dismissBills([next.bill.id])
        let after = try #require(try await standing(hsbc, store).bill)
        #expect(after.id == bill.id && after.isOnMoney(now: Fixture.now))
        try await store.undo(undo)
        #expect(try await standing(hsbc, store).bill?.isOnMoney(now: Fixture.now) == false)
    }

    @Test("Correcting a bill that was put away shows it again")
    func correctedAfterPuttingAway() async throws {
        let (store, bill) = try await overdue()
        _ = try await store.putAwayBill(bill.id, now: Fixture.now)
        _ = try await store.saveBill(
            BillDraft(accountID: hsbc.id, total: .inr(paise: 950_00), minimum: nil, due: bill.bill.dueAt, issued: nil, calendar: Fixture.calendar),
            replacing: bill.id, now: Fixture.now
        )
        #expect(try await standing(hsbc, store).bill?.isOnMoney(now: Fixture.now) == true)
    }

    @Test("The newest bill reads the same without the bills that can't change it", arguments: [nil, 10, 11])
    func newestBill(knownMonth: Int?) async throws {
        let store = try await ledger()
        // Each month's bill was paid late, in the next one's days.
        for (month, paise) in [(9, Int64(900_00)), (10, 700_00), (11, 500_00), (12, 300_00)] {
            _ = try await store.saveBill(BillDraft(
                accountID: hsbc.id, total: .inr(paise: paise), minimum: nil, due: Fixture.date(22, month: month),
                issued: month == knownMonth ? Fixture.date(4, month: month) : nil, calendar: Fixture.calendar
            ), now: Fixture.now)
            guard month < 12 else { continue }
            _ = try await store.add(EntryDraft(
                kind: .cardRepayment, amount: .inr(paise: paise), accountID: hsbc.id, paymentMethod: .bankTransfer, occurredAt: Fixture.date(5, month: month + 1)
            ), now: Fixture.now)
        }
        let id = hsbc.id
        let (newest, all) = try await store.writer.read { db in
            (try LedgerStore.billStatuses(of: id, onlyNewest: true, db), try LedgerStore.billStatuses(of: id, db))
        }
        #expect(all.count == 4 && newest.count == (knownMonth.map { 13 - $0 } ?? 4))
        #expect(newest.first == all.first)
    }

    @Test("Saying a bill is paid pays that bill, however old or far off it is", arguments: [(20, 9), (22, 11), (5, 12), (30, 13)])
    func markedAsPaid(day: Int, month: Int) async throws {
        let store = try await ledger()
        func save(_ paise: Int64, _ due: Date) async throws {
            _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: paise), minimum: nil, due: due, issued: nil, calendar: Fixture.calendar), now: Fixture.now)
        }
        try await save(900_00, Fixture.date(day, month: month))
        // Another bill of the card, on the other side of today.
        try await save(500_00, Fixture.date(month < 12 ? 26 : 1, month: month < 12 ? 12 : 11))
        func statuses() async throws -> [BillStatus] {
            let report = try await store.cardReport(for: hsbc.id, now: Fixture.now, calendar: Fixture.calendar)
            return [report.standing.bill].compactMap(\.self) + report.earlierBills
        }
        let bill = try #require(try await statuses().first { $0.bill.total == .inr(paise: 900_00) })
        let date = bill.paymentDate(now: Fixture.now)
        #expect(date <= Fixture.now)
        _ = try await store.add(EntryDraft(kind: .cardRepayment, amount: bill.remaining, accountID: hsbc.id, paymentMethod: .bankTransfer, occurredAt: date), now: Fixture.now)
        #expect(try await statuses().filter(\.isPaid).map(\.bill.total) == [.inr(paise: 900_00)])
    }

    @Test("A statement date still to come neither keeps a bill unpaid nor starts a cycle")
    func futureStatement() async throws {
        let store = try await ledger()
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 900_00), minimum: nil, due: Fixture.date(10, month: 13), issued: Fixture.date(21), calendar: Fixture.calendar), now: Fixture.now)
        let bill = try #require(try await standing(hsbc, store).bill)
        _ = try await store.add(EntryDraft(kind: .cardRepayment, amount: bill.remaining, accountID: hsbc.id, paymentMethod: .bankTransfer, occurredAt: bill.paymentDate(now: Fixture.now)), now: Fixture.now)
        #expect(try await standing(hsbc, store).bill?.isPaid == true)
        #expect(try await store.cardReport(for: hsbc.id, now: Fixture.now, calendar: Fixture.calendar).isStatementCycle == false)
    }

    @Test("A payment that failed and came back is not spending, and alone it takes nothing off", arguments: ["P2M", "P2A", nil], [true, false])
    func failedPaymentReturned(to payee: String?, backFirst: Bool) async throws {
        let store = try await ledger()
        let debit = mail("Amount Debited: INR 60.00\nAccount Number: XX9001\nDate & Time: 14-12-26, 10:10:41 IST\nTransaction Info: UPI/\(payee ?? "")/612345678905/ANANYA RAO", "d1", at: Fixture.date(14, 10, 12))
        let back = mail("We wish to inform you that your A/c no. XX9001 has been credited with INR 60.00 on 15-12-2026 at 16:00:34 IST by UPI/CRADJ/612345678905/15-12-26. To check your available balance, please click here.", "c1", at: Fixture.date(15, 16, 1))
        if payee != nil { try await receive([backFirst ? back : debit], in: store, now: backFirst ? Fixture.date(15, 17) : Fixture.date(14, 17)) }
        try await receive(payee == nil ? [back] : [debit, back], in: store)
        #expect(try await store.spending() == .zero)
        #expect(try await store.entryCount() == (payee == nil ? 1 : 2))
        #expect(try await store.reviewItems().allSatisfy { if case .unknownMerchant = $0 { true } else { false } })
    }

    private static func returned(_ paise: String, _ reference: String) -> String {
        "We wish to inform you that your A/c no. XX9001 has been credited with INR \(paise) on 15-12-2026 at 16:00:34 IST by UPI/CRADJ/\(reference)/15... To check your available balance, please click here."
    }
    private static func paidByUPI(_ amount: String, _ info: String, day: Int = 14) -> String {
        "Amount Debited: INR \(amount)\nAccount Number: XX9001\nDate & Time: \(day)-12-26, 10:10:41 IST\nTransaction Info: UPI/\(info)"
    }

    @Test("What came back is matched by the bank's own number, whatever arrives first", arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func rightPaymentReturned(order: [Int]) async throws {
        let store = try await ledger()
        let mails = [
            mail(Self.paidByUPI("60.00", "P2M/612345678905/CORNER STORE", day: 15), "d1", at: Fixture.date(15, 10, 12)),
            mail("We wish to inform you that INR 60.00 has been debited from your A/c no. XX9001 on 15-12-2026 12:29:24 at PUR/CITY CINEMA/037000000000001/444000.", "d2", at: Fixture.date(15, 12, 30)),
            mail(Self.returned("60.00", "612345678905"), "c1", at: Fixture.date(15, 16, 1)),
        ]
        for count in 1...3 { try await receive(order.prefix(count).map { mails[$0] }, in: store) }
        #expect(try await store.entryCount() == 3)
        #expect(try await store.spending().confirmed == .inr(paise: 60_00))
        let kinds = try await store.export().entries.reduce(into: [:]) { $0[$1.merchantName] = $1.kind }
        #expect(kinds["CITY CINEMA"] == .purchase && kinds["CORNER STORE"] == .purchase)
    }

    @Test("A bill isn't paid by a payment that came back")
    func returnedBillPayment() async throws {
        let store = try await ledger()
        try await receive([mail(Self.paidByUPI("8250.75", "P2M/612345678907/CREDIT CARD BILL"), "d1", at: Fixture.date(14, 10, 12))], in: store, now: Fixture.date(14, 11))
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 8_250_75), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.date(14, 12))
        let id = try #require(try await store.export().entries.first?.id)
        if try await store.export().entries.first?.kind != .cardRepayment { _ = try await store.markAsCardBill(id) }
        #expect(try await standing(hsbc, store).bill?.isPaid == true)
        try await receive([mail(Self.returned("8250.75", "612345678907"), "c1", at: Fixture.date(15, 16, 1))], in: store)
        #expect(try await standing(hsbc, store).bill?.isPaid == false)
        let flow = try await store.spendingReport(for: SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar), now: Fixture.now, calendar: Fixture.calendar).flow
        #expect(!flow.hasMoneyIn && flow.cardBills.isZero && flow.spent == .zero)
    }

    @Test("Word nobody vouches for that a payment came back changes nothing until the user agrees")
    func unsignedReturn() async throws {
        let store = try await ledger()
        try await receive([
            mail(Self.paidByUPI("2000.00", "P2A/612345678908/ANANYA RAO"), "d1", at: Fixture.date(14, 10, 12)),
            mail(Self.returned("2000.00", "612345678908"), "c1", at: Fixture.date(15, 16, 1), signed: false),
        ], in: store)
        #expect(try await store.spending().awaiting == .inr(paise: 2_000_00))
        let credit = try #require(try await store.export().entries.first { $0.amountMinor > 0 })
        let before = try await store.export().contents
        let undo = try await store.acceptAlerts([credit.id])
        #expect(try await store.spending() == .zero)
        #expect(try await store.export().entries.allSatisfy { $0.kind == .ownTransfer })
        try await store.undo(undo)
        #expect(try await store.export().contents == before)
    }

    @Test("Marked as paid, and then the bank says so too: one payment, and a question")
    func markedThenConfirmed() async throws {
        let store = try await ledger()
        _ = try await store.saveBill(BillDraft(accountID: hsbc.id, total: .inr(paise: 8_250_75), minimum: nil, due: Fixture.date(22), issued: nil, calendar: Fixture.calendar), now: Fixture.date(8))
        _ = try await store.add(EntryDraft(kind: .cardRepayment, amount: .inr(paise: 8_250_75), accountID: hsbc.id, paymentMethod: .bankTransfer, occurredAt: Fixture.date(9)), now: Fixture.date(9))
        try await receive([mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20))], in: store)
        func counted() async throws -> [Money] {
            let report = try await store.spendingReport(for: SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar), now: Fixture.now, calendar: Fixture.calendar)
            return [report.flow.cardBills, try await standing(hsbc, store).bill?.paid ?? .zero]
        }
        #expect(try await counted() == [.inr(paise: 8_250_75), .inr(paise: 8_250_75)])
        let pairs = try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }
        _ = try await store.mergeDuplicate(try #require(pairs.first).link.id)
        #expect(try await store.entryCount() == 1)
        #expect(try await counted() == [.inr(paise: 8_250_75), .inr(paise: 8_250_75)])
    }

    @Test("A statement that calls unexplained credits a payment is believed")
    func statementExplainsCredits() async throws {
        let store = try await ledger()
        try await receive([mail(CardMail.hsbcCredits(day: "10/12/2026"), "c1", .hsbc, at: Fixture.date(10, 20))], in: store)
        let id = try #require(try await store.export().entries.first?.id)
        guard case .payment(var row) = read(CardMail.hsbcPosted(), .hsbc) else { Issue.record(); return }
        row.source = .statement
        row.sourceItemID = "row-1"
        row.status = .posted
        let candidate = row
        try await store.writer.write { db in _ = try LedgerStore.post(candidate, to: id, reason: "", now: Fixture.now, db) }
        #expect(try await store.export().entries.map(\.kind) == [.cardRepayment])
        #expect(try await store.spending() == .zero)
    }

    // MARK: - Limits

    @Test("The first limit and every new one is asked about once; how much is used follows by itself")
    func limitsAreAgreedTo() async throws {
        let store = try await ledger()
        let first = mail(CardMail.axisUse("425.00", day: 10, available: "90,000.00", limit: "1,00,000.00"), "a1", at: Fixture.date(10, 13, 6))
        try await receive([first], in: store, now: Fixture.date(11, 9))
        let proposal = try #require(try await limits(store).first)
        #expect(proposal.amount == .inr(paise: 1_00_000_00) && proposal.current == nil && proposal.cards == [axis])
        #expect(try await standing(axis, store).limit == nil)

        let undo = try await store.setCreditLimit(proposal.amount, for: [axis.id], insteadOf: proposal.amount, now: Fixture.now)
        #expect(try await limits(store).isEmpty)
        #expect(try await standing(axis, store).used == .inr(paise: 10_000_00))
        #expect(try await standing(axis, store).usedShare == 0.1)
        try await store.undo(undo)
        #expect(try await limits(store) == [proposal])
        _ = try await store.setCreditLimit(proposal.amount, for: [axis.id], insteadOf: proposal.amount, now: Fixture.now)

        let second = mail(CardMail.axisUse("500.00", day: 12, available: "89,500.00", limit: "1,00,000.00"), "a2", at: Fixture.date(12, 13, 6))
        // Written on the 11th and only delivered now. It must not win.
        let late = mail(CardMail.axisUse("1.00", day: 11, available: "89,999.00", limit: "1,00,000.00"), "a0", at: Fixture.date(13, 13, 6))
        try await receive([first, second, late], in: store, now: Fixture.date(13, 20))
        #expect(try await limits(store).isEmpty)
        #expect(try await standing(axis, store).used == .inr(paise: 10_500_00))
        #expect(try await standing(axis, store).seenAt == Fixture.date(12, 13, 5) + 22)

        let raised = mail(CardMail.axisUse("9.00", day: 14, available: "4,89,491.00", limit: "5,00,000.00"), "a3", at: Fixture.date(14, 13, 6))
        try await receive([first, second, late, raised], in: store)
        let change = try #require(try await limits(store).first)
        #expect(change.amount == .inr(paise: 5_00_000_00) && change.current == .inr(paise: 1_00_000_00))
        _ = try await store.refuseLimit(change.amount, for: [axis.id])
        #expect(try await limits(store).isEmpty)
        #expect(try await standing(axis, store).limit?.amount == .inr(paise: 1_00_000_00))
    }

    @Test("A bank that prints only what is left and what is owed still gives the limit, and the user may set another")
    func summedLimit() async throws {
        let store = try await ledger()
        try await receive([mail(CardMail.hsbcUse("612.40", day: 15, available: "163042.11", due: "36957.89"), "h1", .hsbc, at: Fixture.date(15, 13))], in: store)
        let proposal = try #require(try await limits(store).first)
        #expect(proposal.amount == .inr(paise: 2_00_000_00) && proposal.figures.owedMinor == 36_957_89)
        _ = try await store.setCreditLimit(.inr(paise: 1_50_000_00), for: [hsbc.id], insteadOf: proposal.amount, now: Fixture.now)
        #expect(try await limits(store).isEmpty)
        #expect(try await standing(hsbc, store).limit?.origin == .user)
        #expect(try await standing(hsbc, store).used == .inr(paise: 36_957_89))
    }

    @Test("One limit over two Axis cards is one question, and either card's alert moves both")
    func sharedLimit() async throws {
        let second = Account(id: .init("axis-2"), name: "Axis two", kind: .creditCard, issuer: .axis, lastFour: "5555", createdAt: Fixture.date(4, month: 11))
        let store = try await ledger(with: [axis, second, hsbc])
        try await receive([
            mail(CardMail.axisUse("425.00", day: 10, available: "90,000.00", limit: "1,00,000.00"), "a1", at: Fixture.date(10, 13, 6)),
            mail(CardMail.axisUse("500.00", day: 12, available: "89,500.00", limit: "1,00,000.00", card: "XX5555"), "a2", at: Fixture.date(12, 13, 6)),
        ], in: store)
        let proposals = try await limits(store)
        #expect(proposals.count == 1 && proposals.first?.cards.map(\.id) == [axis.id, second.id])
        _ = try await store.setCreditLimit(.inr(paise: 1_00_000_00), for: [axis.id, second.id], now: Fixture.now)
        #expect(try await standing(axis, store).used == .inr(paise: 10_500_00))
        #expect(try await standing(axis, store).sharing == [second.id])
        #expect(try await store.export().creditLimits.count == 1)
        // One the user takes out of the question isn't asked about again.
        _ = try await store.setCreditLimit(nil, for: [axis.id, second.id])
        #expect(try await limits(store).count == 1)
        _ = try await store.setCreditLimit(.inr(paise: 1_00_000_00), for: [axis.id], insteadOf: .inr(paise: 1_00_000_00), leavingOut: [axis.id, second.id], now: Fixture.now)
        #expect(try await limits(store).isEmpty)
        #expect(try await standing(second, store).limit == nil)
        _ = try await store.setCreditLimit(.inr(paise: 1_00_000_00), for: [axis.id, second.id], now: Fixture.now)
        // Forgetting it for one card leaves the other's.
        _ = try await store.setCreditLimit(nil, for: [second.id])
        #expect(try await standing(axis, store).limit != nil)
        #expect(try await standing(second, store).limit == nil)
    }

    @Test("Figures from an email nobody vouches for wait with its payment, and go when it does")
    func unsignedFigures() async throws {
        let store = try await ledger()
        try await receive([mail(CardMail.axisUse("425.00", day: 10, available: "90,000.00", limit: "1,00,000.00"), "a1", at: Fixture.date(10, 13, 6), signed: false)], in: store)
        #expect(try await limits(store).isEmpty)
        let id = try #require(try await store.export().entries.first?.id)
        _ = try await store.acceptAlerts([id])
        #expect(try await limits(store).count == 1)
        let undo = try await store.delete(id).undo
        #expect(try await limits(store).isEmpty)
        try await store.undo(undo)
        #expect(try await limits(store).count == 1)
    }

    // MARK: - Money in

    @Test("Money that came in is not spending, and the user can call it their own")
    func moneyIn() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisCredit("1500.00", day: 14), "c1", at: Fixture.date(14, 10, 1)),
            mail("We wish to inform you that your A/c no. XX9001 has been credited with INR 80000.00 on 15-12-2026 at 16:38:26 IST by NEFT/ABCDN20000000001/SAMPLE PAYER. To check your available balance, please click here.", "c2", at: Fixture.date(15, 16, 39)),
        ], in: store)
        let month = SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar)
        func flow() async throws -> CashFlow { try await store.spendingReport(for: month, now: Fixture.now, calendar: Fixture.calendar).flow }
        #expect(try await flow().arrived == .inr(paise: 81_500_00))
        #expect(try await store.spending() == .zero)
        let rows = try await store.moneyInRows(in: month.interval)
        #expect(rows.map(\.entry.merchantName) == ["SAMPLE PAYER", "ASHA RAO"] && rows.map(\.entry.paymentMethod) == [.bankTransfer, .upi])
        #expect(rows[0].canBecome(.ownTransfer) && rows[0].canBecome(.refund) && !rows[0].canBecome(.income))

        let undo = try await store.markAsOwnTransfer(rows[0].id).undo
        #expect(try await flow().arrived == .inr(paise: 1_500_00))
        _ = try await store.markAsMoneyIn(rows[0].id)
        #expect(try await flow().arrived == .inr(paise: 81_500_00))
        await #expect(throws: LedgerError.changedSinceUndo) { try await store.undo(undo) }
    }

    @Test("Credits a card doesn't explain are never taken for granted, nor counted beside the same repayment", arguments: [true, false])
    func unexplainedCredits(postedFirst: Bool) async throws {
        let store = try await ledger()
        let posted = mail(CardMail.hsbcPosted(day: "09-DEC-2026"), "p1", .hsbc, at: Fixture.date(11, 20))
        let credits = mail(CardMail.hsbcCredits(day: "12/12/2026"), "c1", .hsbc, at: Fixture.date(12, 20))
        try await receive([postedFirst ? posted : credits], in: store, now: Fixture.date(12, 21))
        try await receive([posted, credits], in: store)
        #expect(try await store.spending().confirmed.isZero)
        let pairs = try await store.reviewItems().compactMap { if case .possibleDuplicate(let pair) = $0 { pair } else { nil } }
        #expect(pairs.count == 1)
        _ = try await store.mergeDuplicate(try #require(pairs.first).link.id)
        let entries = try await store.export().entries
        #expect(entries.count == 1 && entries.first?.kind == .cardRepayment)
    }

    @Test("A repayment the user first took for a refund is one again once they say it is the same")
    func creditsAgreedTo() async throws {
        let store = try await ledger()
        try await receive([mail(CardMail.hsbcCredits(day: "10/12/2026"), "c1", .hsbc, at: Fixture.date(10, 20))], in: store, now: Fixture.date(10, 21))
        _ = try await store.acceptAlerts([try #require(try await store.export().entries.first?.id)])
        try await receive([mail(CardMail.hsbcPosted(day: "10-DEC-2026"), "p1", .hsbc, at: Fixture.date(11, 20))], in: store)
        for case .possibleDuplicate(let pair) in try await store.reviewItems() { _ = try await store.mergeDuplicate(pair.link.id) }
        let entries = try await store.export().entries
        #expect(entries.map(\.kind) == [.cardRepayment])
        #expect(try await store.spending().confirmed.isZero)
    }

    // MARK: - Catching up, and leaving

    @Test("What an earlier version set aside is read again after an update, without adding anything twice")
    func readsAgain() async throws {
        let store = try await ledger()
        let mails = [
            mail(CardMail.axisCredit("1500.00", day: 14), "c1", at: Fixture.date(14, 10, 1)),
            mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20)),
            mail(CardMail.axisStatement(), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9)),
            mail(CardMail.axisUse("425.00", day: 10, available: "90,000.00", limit: "1,00,000.00"), "a1", at: Fixture.date(10, 13, 6)),
        ]
        try await receive([mails[3]], in: store)
        try await store.writer.write { db in
            // As version 2 left them.
            try db.execute(sql: "DELETE FROM cardSnapshot")
            for (id, outcome) in [("c1", "moneyIn"), ("p1", "cardRepayment"), ("s1", "statement")] {
                try SourceItem(source: .email, sourceScope: Self.scope, sourceItemID: id, outcome: outcome, parserVersion: "email-2", processedAt: Fixture.date(16, 10)).insert(db)
            }
        }
        #expect(try await limits(store).isEmpty)
        try await receive(mails, in: store)
        #expect(try await store.entryCount() == 3)
        #expect(try await bills(store).count == 1)
        #expect(try await limits(store).count == 1)
        let contents = try await store.export().contents
        try await receive(mails, in: store)
        #expect(try await store.export().contents == contents)
    }

    @Test("Going further back adds what came before the first import, and says from when there is mail")
    func earlierMail() async throws {
        let store = try await ledger()
        let old = mail(CardMail.axisUse("77.00", day: 10, available: "1.00", limit: "2.00").replacing("10-12-2026", with: "10-09-2026"), "old", at: Fixture.date(10, 13, 6, month: 9))
        let importer = try await receive([old, mail(CardMail.axisCredit("1500.00", day: 14), "c1", at: Fixture.date(14, 10, 1))], in: store)
        // This month and all of the last.
        #expect(try await store.sourceConnection(.email)?.coveredFrom == Fixture.date(1, 0, month: 11))
        #expect(try await store.entryCount() == 1)
        try await importer.readEarlier()
        #expect(try await store.entryCount() == 2)
        let connection = try #require(try await store.sourceConnection(.email))
        #expect(connection.coveredFrom == Fixture.date(3, 0, month: 8) && connection.checkpoint == nil && connection.completedThrough == Fixture.now)
    }

    @Test("Disconnecting takes the suggestions along and leaves what the user agreed to; erasing leaves nothing")
    func leaving() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.axisStatement(), "s1", subject: CardMail.axisStatementSubject, at: Fixture.date(16, 9)),
            mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(12, 9)),
            mail(CardMail.axisUse("425.00", day: 10, available: "90,000.00", limit: "1,00,000.00"), "a1", at: Fixture.date(10, 13, 6)),
        ], in: store)
        _ = try await agree(try #require(try await bills(store).first { $0.card?.id == axis.id }), store)
        _ = try await store.setCreditLimit(.inr(paise: 1_00_000_00), for: [axis.id], now: Fixture.now)
        try await store.disconnectSource(.email, removingEvidence: true)
        #expect(try await store.reviewItems().isEmpty)
        let left = try await standing(axis, store)
        #expect(left.bill != nil && left.limit != nil && left.used == nil && left.seenAt == nil)

        // An unused card can be deleted, and takes its bill and limit with it.
        try await store.deleteAccount(axis.id)
        let export = try await store.export()
        #expect(export.cardBills.isEmpty && export.creditLimits.isEmpty && export.creditLimitCards.isEmpty)
        try await store.eraseAllRecords(now: Fixture.now)
        #expect(try await store.cardStandings().isEmpty)
    }

    @Test("A paid bill goes with the mail that shows it was paid, or it would ask again")
    func paidBillLeaves() async throws {
        let store = try await ledger()
        try await receive([
            mail(CardMail.hsbcReminder(), "r1", .hsbc, at: Fixture.date(8, 9)),
            mail(CardMail.hsbcPosted(), "p1", .hsbc, at: Fixture.date(10, 20)),
        ], in: store)
        _ = try await agree(try #require(try await bills(store).first), store)
        #expect(try await standing(hsbc, store).bill?.isPaid == true)
        try await store.disconnectSource(.email, removingEvidence: true)
        #expect(try await standing(hsbc, store).bill == nil)
    }

    // MARK: - A card's page

    @Test("A card's page counts from its last statement, and its figure is the shared total")
    func cardPage() async throws {
        let store = try await ledger()
        for (day, paise) in [(3, 100_00), (8, 200_00), (16, 40_00)] as [(Int, Int64)] {
            _ = try await store.add(EntryDraft(amount: .inr(paise: paise), merchantName: "Shop \(day)", categoryID: SpendingCategory.cafes, accountID: axis.id, paymentMethod: .card, occurredAt: Fixture.date(day)), now: Fixture.now)
        }
        func page() async throws -> CardReport { try await store.cardReport(for: axis.id, now: Fixture.now, calendar: Fixture.calendar) }
        #expect(try await page().isStatementCycle == false)
        #expect(try await page().total.confirmed == .inr(paise: 340_00))
        // Last seen a statement on 5 October, so this cycle began on 5 December.
        _ = try await store.saveBill(BillDraft(accountID: axis.id, total: .inr(paise: 1_00), minimum: nil, due: Fixture.date(25, month: 10), issued: Fixture.date(5, month: 10), calendar: Fixture.calendar), now: Fixture.now)
        let report = try await page()
        #expect(report.isStatementCycle && report.cycle == DateInterval(start: Fixture.date(5, 0), end: Fixture.date(5, 0, month: 13)))
        #expect(report.total.confirmed == .inr(paise: 240_00) && report.payments.count == 2)
        #expect(try Money.sum(report.categories.map(\.total.confirmed)) == report.total.confirmed)
    }
}
