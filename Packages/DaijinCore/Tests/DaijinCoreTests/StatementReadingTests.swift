import Foundation
import Testing
@testable import DaijinCore

@Suite("Reading statements")
struct StatementReadingTests {
    typealias Synthetic = SyntheticStatement

    private func read(_ file: Data, password: String? = nil) throws -> StatementReadout {
        try StatementFile().read(file, password: password, now: Fixture.now)
    }
    private func day(_ day: Int, _ month: Int = 12) -> Date { BankDate.date(year: 2026, month: month, day: day)! }

    // MARK: - Axis card CSV

    @Test("An Axis card CSV gives every row its meaning, and the sums agree")
    func axisCard() throws {
        let readout = try read(Synthetic.axisCard())
        #expect(readout.layout == .axisCardCSV && readout.digits == "1234")
        #expect(readout.period == day(1)...day(31))
        #expect(readout.rows.map(\.candidate.kind) == [.purchase, .cardRepayment, .refund])
        #expect(readout.rows.map(\.candidate.amount.minorUnits) == [-425_00, 1_000_00, 100_00])
        #expect(readout.rows[0].candidate.eventAt == BankDate.noon(of: day(15)) && !readout.rows[0].candidate.isEventTimeExact)
        #expect(readout.totals.openingMinor == -1_000_00 && readout.totals.closingMinor == -325_00)
        #expect(readout.problems.isEmpty)
        // No real sample has proven this layout, so nothing counts by itself.
        #expect(readout.rows.allSatisfy { $0.candidate.needsCheck })
    }

    @Test("Quotes, commas and line breaks inside a field stay in the field")
    func quoting() throws {
        let readout = try read(Synthetic.axisCard(purchases: "1,00,425.00", rows: [
            "15/12/2026,\"SHARMA, SONS \"\"AND\"\" CO\nMUMBAI\",\"1,00,425.00\",Debit",
            "16/12/2026,PAYMENT RECEIVED,1000,Credit", "18/12/2026,REFUND CAFE,100.00,Credit",
        ]))
        #expect(readout.rows[0].candidate.merchantText == "SHARMA, SONS \"AND\" CO MUMBAI")
        #expect(readout.rows[0].candidate.amount.minorUnits == -1_00_425_00)
        #expect(readout.rows[1].candidate.amount.minorUnits == 1_000_00)
        #expect(throws: StatementError.damaged) { try read(Data("Date,\"never closed".utf8)) }
    }

    @Test("Fees, interest, tax and cash are told from purchases", arguments: [
        ("LATE PAYMENT FEE", LedgerEntry.Kind.fee, StatementTotals.Group.fees), ("GST @ 18% ON INTEREST", .fee, .fees),
        ("FINANCE CHARGES", .fee, .interest), ("INTEREST ON CASH ADVANCE", .fee, .interest),
        ("CASH WITHDRAWAL ATM MG ROAD", .ownTransfer, .cash), ("CASH ADVANCE FEE", .fee, .fees),
        ("BESCOM CHARGES ONLINE", .purchase, .purchases), ("PAYMENT GATEWAY SHOP", .purchase, .purchases),
    ])
    func debits(details: String, kind: LedgerEntry.Kind, group: StatementTotals.Group) {
        let meaning = StatementMeaning(details: details, reference: nil, isDebit: true, isCard: true)
        #expect(meaning.kind == kind && meaning.group == group)
    }

    @Test("A credit without a word for it is a refund the user has to check")
    func unnamedCredit() {
        let meaning = StatementMeaning(details: "CAFE MOCHA", reference: nil, isDebit: false, isCard: true)
        #expect(meaning.kind == .refund && meaning.isUncertain)
    }

    @Test("A row that can't be read is reported by its line, and never dropped", arguments: [
        ("17/12/2026,KIOSK,bad,Debit", UnreadPlace.Reason.amount), ("17/12/2026,KIOSK,90.00,", .direction),
        ("17/12/2026,KIOSK,90.00,Maybe", .direction), ("47/12/2026,KIOSK,90.00,Debit", .date),
        ("17/12/2026,KIOSK,-90.00,Debit", .direction), ("17/12/2026,KIOSK,,Debit", .amount),
        ("17/02/2027,KIOSK,90.00,Debit", .outsidePeriod), ("KIOSK,17/12/2026,90.00,Debit", .row),
        ("17/12/2026,KIOSK,\"1,0,0.00\",Debit", .amount),
    ])
    func unread(row: String, reason: UnreadPlace.Reason) throws {
        let readout = try read(Synthetic.axisCard(extra: [row]))
        #expect(readout.unread.map(\.reason) == [reason])
        #expect(readout.unreadablePositions == ["Line 15"])
        #expect(readout.problems.contains { if case .unread = $0 { true } else { false } })
    }

    @Test("Two missing rows that cancel out are still noticed")
    func cancellingRows() throws {
        // ₹100 out and ₹100 in are missing. The balance agrees all the same.
        let readout = try read(Synthetic.axisCard(purchases: "525.00", credits: "200.00"))
        #expect(!readout.problems.contains { if case .unexplained = $0 { true } else { false } })
        #expect(readout.problems == [.totalDiffers(paise: 100_00), .totalDiffers(paise: 100_00)])
    }

    @Test("One paisa is enough to stop it")
    func onePaisa() throws {
        #expect(try read(Synthetic.axisCard(closing: "325.01")).problems == [.unexplained(paise: -1)])
    }

    @Test("A statement without totals or a period can't be verified")
    func withoutTotals() throws {
        let bare = Data("""
            Axis Bank Credit Card Statement
            Date,Transaction Details,Amount (INR),Debit/Credit
            15/12/2026,CAFE,425.00,Debit
            """.utf8)
        #expect(try read(bare).problems == [.noPeriod, .noOpening, .noIndependentTotals])
    }

    @Test("A header is a whole cell: \"Description\" is not a credit column")
    func wholeHeaders() throws {
        let file = Data("""
            Axis Bank Account Statement
            Date,Description,Debit,Credit,Balance
            02/12/2026,CAFE,10.00,,90.00
            """.utf8)
        let readout = try read(file)
        #expect(readout.layout == .axisAccountCSV)
        #expect(readout.rows.map(\.candidate.amount.minorUnits) == [-10_00])
    }

    // MARK: - Refusals

    @Test("Anything unknown is refused with its reason")
    func refusals() {
        func refusal(_ text: String) -> StatementError? {
            do { _ = try read(Data(text.utf8)); return nil } catch { return error as? StatementError }
        }
        #expect(refusal("hello") == .unknownLayout)
        #expect(refusal("HDFC Bank\nDate,Particulars,Debit,Credit,Balance\n02/12/2026,CAFE,10.00,,90.00") == .unknownBank)
        #expect(refusal("Axis Bank\nDate,Details,Points\n02/12/2026,CAFE,10") == .unknownLayout)
        #expect(refusal("Axis Bank Credit Card\nCurrency,USD\nDate,Details,Amount,Debit/Credit\n02/12/2026,CAFE,10.00,Debit") == .otherCurrency)
        #expect(throws: StatementError.spreadsheet) { try read(Data([0x50, 0x4B, 0x03, 0x04, 0x00])) }
        #expect(throws: StatementError.damaged) { try read(Data("%PDF-1.7 broken".utf8)) }
        #expect(throws: StatementError.axisPDF) { try read(Synthetic.pdf([[Synthetic.plain("Axis Bank Credit Card Statement")]])) }
        #expect(throws: StatementError.unknownBank) { try read(Synthetic.pdf([[Synthetic.plain("Some Bank Statement")]])) }
        #expect(throws: StatementError.noText) { try read(Synthetic.pdf([[]])) }
    }

    // MARK: - HSBC card PDF

    @Test("An HSBC card PDF is read across pages, even when the header isn't repeated")
    func hsbcCard() throws {
        let readout = try read(Synthetic.hsbcCard())
        #expect(readout.layout == .hsbcCardPDF && readout.digits == "9876" && readout.period == day(1)...day(31))
        #expect(readout.rows.map(\.candidate.amount.minorUnits) == [-425_00, 1_000_00, 100_00])
        #expect(readout.rows.map(\.candidate.merchantText) == ["CAFE MOCHA BENGALURU", "PAYMENT RECEIVED", "REFUND CAFE MOCHA"])
        #expect(readout.rows.map { BankDate.calendar.startOfDay(for: $0.candidate.eventAt) } == [day(15), day(16), day(18)])
        #expect(readout.rows[2].position == "Page 2, line 1")
        #expect(readout.problems.isEmpty)
    }

    @Test("A password is asked for, checked and needed only to open the file")
    func password() throws {
        let file = Synthetic.hsbcCard(password: "test1234")
        #expect(throws: StatementError.passwordNeeded) { try read(file) }
        #expect(throws: StatementError.wrongPassword) { try read(file, password: "nope") }
        #expect(try read(file, password: "test1234").problems.isEmpty)
    }

    @Test("A missing or unknown page blocks verification, even when the sums agree")
    func pages() throws {
        let missing = try read(Synthetic.hsbcCard(secondPage: nil))
        #expect(missing.unread.contains(UnreadPlace(position: "Page 2", reason: .missingPage)))

        let extra = Synthetic.pdf([
            [Synthetic.plain("HSBC India Credit Card Statement"), Synthetic.cardHeader, Synthetic.cardRow("15/12/2026", "CAFE", "425.00")],
            [Synthetic.plain("Something nobody has seen before")],
        ])
        #expect(try read(extra).unread == [UnreadPlace(position: "Page 2", reason: .page)])
        let terms = Synthetic.pdf([
            [Synthetic.plain("HSBC India Credit Card Statement"), Synthetic.cardHeader, Synthetic.cardRow("15/12/2026", "CAFE", "425.00")],
            [Synthetic.plain("Terms and conditions"), Synthetic.plain("Interest is 3.49% a month.")],
        ])
        #expect(try read(terms).unread.isEmpty)
    }

    @Test("A long shop name continues on the next line")
    func continuation() throws {
        let readout = try read(Synthetic.hsbcCard(firstRows: [
            Synthetic.cardRow("15DEC", "CAFE MOCHA", "425.00"), [.init(x: 110, string: "BENGALURU IN")],
            Synthetic.cardRow("16DEC", "PAYMENT RECEIVED", "1,000.00CR"),
        ]))
        #expect(readout.rows[0].candidate.merchantText == "CAFE MOCHA BENGALURU IN")
        #expect(readout.problems.isEmpty)
    }

    @Test("A text far longer than any statement is refused before it is read")
    func longText() {
        let file = Data(repeating: UInt8(ascii: "a"), count: StatementFile.largestText + 1)
        #expect(throws: StatementError.tooLarge) { try StatementFile().read(file, now: Fixture.now) }
    }

    // MARK: - Accounts

    @Test("An Axis account CSV tells shops, people, cards, cash and charges apart")
    func axisAccount() throws {
        let readout = try read(Synthetic.axisAccount())
        #expect(readout.layout == .axisAccountCSV && readout.digits == "5678")
        #expect(readout.rows.map(\.candidate.kind) == [.purchase, .cardRepayment])
        #expect(readout.rows[0].candidate.merchantText == "TESTX CAFE" && readout.rows[0].candidate.paymentMethod == .upi)
        #expect(readout.rows[0].candidate.referenceKind == .upi && readout.rows[0].candidate.referenceValue == "600000000003")
        #expect(readout.problems.isEmpty)
    }

    @Test("Bank account words", arguments: [
        ("UPI/P2A/600000000004/ASHA RAO/UPI", true, LedgerEntry.Kind.unresolved), ("ATM/CASH WDL/MG ROAD", true, .ownTransfer),
        ("SMS ALERT CHARGES", true, .fee), ("POS/TESTX MART/BLR", true, .purchase), ("NEFT/SOMEONE", true, .unresolved),
        ("SALARY TESTX LTD", false, .income), ("UPI/REFUND/600000000005/TESTX", false, .refund), ("CREDIT CARD BILL HSBC", true, .cardRepayment),
        ("ATM WITHDRAWAL CHARGES", true, .fee), ("CASH WITHDRAWAL CHARGES", true, .fee),
    ])
    func accountWords(details: String, isDebit: Bool, kind: LedgerEntry.Kind) {
        #expect(StatementMeaning(details: details, reference: nil, isDebit: isDebit, isCard: false).kind == kind)
    }

    @Test("Every running balance is checked, and a gap is pinned to its row")
    func runningBalance() throws {
        let readout = try read(Synthetic.axisAccount(rows: [
            "02/12/2026,UPI/P2M/600000000003/TESTX CAFE/UPI,150.00,,\"4,850.00\"",
            "10/12/2026,SMS ALERT CHARGES,10.00,,\"4,820.00\"",
            "16/12/2026,CREDIT CARD PAYMENT,\"1,000.00\",,\"3,820.00\"",
        ], extra: ["Closing Balance,,,,\"3,820.00\""]))
        #expect(readout.problems == [.unexplained(paise: -20_00), .balanceDiffers(position: "Line 8")])
    }

    @Test("An overdrawn balance keeps its sign")
    func overdrawn() throws {
        let readout = try read(Synthetic.axisAccount(opening: "5.00", rows: ["02/12/2026,POS/KIOSK,10.00,,5.00 DR"], extra: ["Closing Balance,,,,5.00 DR"]))
        #expect(readout.rows[0].balanceMinor == -5_00 && readout.problems.isEmpty)
    }

    @Test("An HSBC account PDF puts each amount in the column it stands under")
    func hsbcAccount() throws {
        let readout = try read(Synthetic.hsbcAccount())
        #expect(readout.layout == .hsbcAccountPDF)
        #expect(readout.rows.map(\.candidate.kind) == [.income, .cardRepayment])
        #expect(readout.rows.map(\.candidate.amount.minorUnits) == [2_000_00, -325_00])
        #expect(readout.rows.map(\.balanceMinor) == [4_500_00, 4_175_00])
        #expect(readout.problems.isEmpty)
    }
}
