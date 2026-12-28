import CoreGraphics
import CoreText
import Foundation
@testable import DaijinCore

/// Invented statements. The people, shops, numbers and even the layouts are made
/// up from public descriptions: none of this is a bank's real file, and passing
/// these tests says nothing about one.
enum SyntheticStatement {
    struct Row {
        var date: String
        var details: String
        var amount: String
        var isCredit = false
        var reference = ""
    }

    static func axisCard(
        period: String = "01/12/2026 to 31/12/2026",
        opening: String = "1,000.00", closing: String = "325.00",
        purchases: String = "425.00", payments: String = "1,000.00", credits: String = "100.00", charges: String = "0.00",
        rows: [String] = [
            "15/12/2026,CAFE MOCHA BENGALURU,425.00,Debit",
            "16/12/2026,PAYMENT RECEIVED - THANK YOU,\"1,000.00\",Credit",
            "18/12/2026,REFUND CAFE MOCHA BENGALURU,100.00,Credit",
        ],
        extra: [String] = []
    ) -> Data {
        Data(([
            "Axis Bank Credit Card Statement",
            "Card No,XXXX XXXX XXXX 1234",
            "Statement Period,\(period)",
            "Previous Balance,\"\(opening)\"",
            "Payments,\"\(payments)\"",
            "Credits,\"\(credits)\"",
            "Purchases,\"\(purchases)\"",
            "Other Debit & Charges,\"\(charges)\"",
            "Total Payment Due,\"\(closing)\"",
            "",
            "Date,Transaction Details,Amount (INR),Debit/Credit",
        ] + rows + extra).joined(separator: "\r\n").utf8)
    }

    static func axisAccount(
        period: String = "01/12/2026 to 31/12/2026",
        opening: String = "5,000.00", closing: String = "3,850.00",
        rows: [String] = [
            "02/12/2026,UPI/P2M/600000000003/TESTX CAFE/UPI,150.00,,\"4,850.00\"",
            "16/12/2026,CREDIT CARD PAYMENT NETBANKING,\"1,000.00\",,\"3,850.00\"",
        ],
        extra: [String] = ["Closing Balance,,,,\"3,850.00\""]
    ) -> Data {
        Data(([
            "Axis Bank Account Statement",
            "Account No,XXXXXXXXXXX5678",
            "Statement Period,\(period)",
            "Opening Balance,\"\(opening)\"",
            "",
            "Tran Date,Particulars,Debit,Credit,Balance",
        ] + rows + extra).joined(separator: "\n").utf8)
    }

    // MARK: - PDF

    /// A piece of text at a place on the page.
    struct Text {
        var x: Double
        var string: String
        var isRightAligned = false
    }

    /// Draws each page from the top, one line per element.
    static func pdf(_ pages: [[[Text]]], password: String? = nil) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        var info: [CFString: Any] = [:]
        if let password { info = [kCGPDFContextUserPassword: password, kCGPDFContextOwnerPassword: password + "-owner"] }
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info as CFDictionary)!
        let font = CTFontCreateWithName("Helvetica" as CFString, 9, nil)
        for page in pages {
            context.beginPDFPage(nil)
            for (index, line) in page.enumerated() {
                for text in line {
                    let drawn = CTLineCreateWithAttributedString(NSAttributedString(
                        string: text.string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
                    ))
                    let width = CTLineGetTypographicBounds(drawn, nil, nil, nil)
                    context.textPosition = CGPoint(x: text.isRightAligned ? text.x - width : text.x, y: 800 - Double(index) * 16)
                    CTLineDraw(drawn, context)
                }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func line(_ label: String, _ value: String) -> [Text] { [Text(x: 40, string: label), Text(x: 540, string: value, isRightAligned: true)] }
    static func plain(_ text: String) -> [Text] { [Text(x: 40, string: text)] }

    static let cardHeader = [Text(x: 40, string: "Date"), Text(x: 110, string: "Transaction details"), Text(x: 540, string: "Amount (INR)", isRightAligned: true)]
    static func cardRow(_ date: String, _ details: String, _ amount: String) -> [Text] {
        [Text(x: 40, string: date), Text(x: 110, string: details), Text(x: 540, string: amount, isRightAligned: true)]
    }

    static func hsbcCard(
        secondPage: [[Text]]? = [
            cardRow("18DEC", "REFUND CAFE MOCHA", "100.00CR"),
            plain("Page 2 of 2"),
        ],
        firstRows: [[Text]] = [
            cardRow("15DEC", "CAFE MOCHA BENGALURU", "425.00"),
            cardRow("16DEC", "PAYMENT RECEIVED", "1,000.00CR"),
        ],
        closing: String = "325.00",
        password: String? = nil
    ) -> Data {
        pdf([[
            plain("HSBC India Credit Card Statement"),
            line("Card number", "XXXX XXXX XXXX 9876"),
            line("Statement period", "01 DEC 2026 - 31 DEC 2026"),
            line("Previous balance", "1,000.00"),
            line("Purchases", "425.00"),
            line("Payments", "1,000.00"),
            line("Refunds and credits", "100.00"),
            line("Total payment due", closing),
            plain("Page 1 of 2"),
            cardHeader,
        ] + firstRows] + (secondPage.map { [$0] } ?? []), password: password)
    }

    static let accountHeader = [
        Text(x: 40, string: "Date"), Text(x: 110, string: "Details"), Text(x: 360, string: "Withdrawals", isRightAligned: true),
        Text(x: 450, string: "Deposits", isRightAligned: true), Text(x: 540, string: "Balance", isRightAligned: true),
    ]
    static func accountRow(_ date: String, _ details: String, out: String = "", in deposit: String = "", _ balance: String) -> [Text] {
        [
            Text(x: 40, string: date), Text(x: 110, string: details), Text(x: 360, string: out, isRightAligned: true),
            Text(x: 450, string: deposit, isRightAligned: true), Text(x: 540, string: balance, isRightAligned: true),
        ].filter { !$0.string.isEmpty }
    }

    static func hsbcAccount(rows: [[Text]]? = nil, closing: String = "4,175.00") -> Data {
        pdf([[
            plain("HSBC India Savings Account Statement"),
            line("Account number", "XXX-XXX5678"),
            line("Statement period", "01/12/2026 to 31/12/2026"),
            line("Opening balance", "2,500.00"),
            accountHeader,
        ] + (rows ?? [
            accountRow("01/12/2026", "SALARY TESTX LTD", in: "2,000.00", "4,500.00"),
            accountRow("20/12/2026", "HSBC CREDIT CARD AUTOPAY", out: "325.00", "4,175.00"),
        ]) + [line("Closing balance", closing), plain("Page 1 of 1")]])
    }
}
