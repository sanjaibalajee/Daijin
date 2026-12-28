#if DEBUG
import UIKit

/// Invented statements for UI tests, handed over in order instead of opening
/// Files. `DAIJIN_FAKE_STATEMENTS` names them, separated by commas.
enum StatementRehearsal {
    private static var waiting = (ProcessInfo.processInfo.environment["DAIJIN_FAKE_STATEMENTS"] ?? "")
        .split(separator: ",").map(String.init)

    static func next() -> Data? {
        guard !waiting.isEmpty else { return nil }
        return switch waiting.removeFirst() {
        case "card": card(extra: [])
        case "torn": card(extra: ["17/11/2026,KIOSK,smudged,Debit"])
        case "bank": bank
        case "locked": lockedPDF
        default: Data("Sheet,of,something,else".utf8)
        }
    }

    private static func card(extra: [String]) -> Data {
        Data(([
            "Axis Bank Credit Card Statement", "Card No,XXXX XXXX XXXX 4321", "Statement Period,01/11/2026 to 30/11/2026",
            "Previous Balance,\"1,000.00\"", "Payments,\"1,000.00\"", "Credits,100.00", "Purchases,\"1,240.50\"",
            "Other Debit & Charges,59.00", "Total Payment Due,\"1,199.50\"", "",
            "Date,Transaction Details,Amount (INR),Debit/Credit",
            "04/11/2026,THIRD WAVE COFFEE BENGALURU,425.00,Debit", "06/11/2026,PAYMENT RECEIVED - THANK YOU,\"1,000.00\",Credit",
            "09/11/2026,BIGBASKET,815.50,Debit", "12/11/2026,REFUND THIRD WAVE COFFEE BENGALURU,100.00,Credit",
            "20/11/2026,LATE PAYMENT FEE,59.00,Debit",
        ] + extra).joined(separator: "\n").utf8)
    }

    private static let bank = Data([
        "Axis Bank Account Statement", "Account No,XXXXXXXXXXX5678", "Statement Period,01/11/2026 to 30/11/2026",
        "Opening Balance,\"5,000.00\"", "", "Tran Date,Particulars,Debit,Credit,Balance",
        "05/11/2026,NEFT 0099 BILLER,\"1,000.00\",,\"4,000.00\"", "Closing Balance,,,,\"4,000.00\"",
    ].joined(separator: "\n").utf8)

    /// The password is "daijin".
    private static var lockedPDF: Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextUserPassword as String: "daijin", kCGPDFContextOwnerPassword as String: "daijin-owner",
        ]
        let lines: [[(Double, String)]] = [
            [(40, "HSBC India Credit Card Statement")], [(40, "Card number"), (400, "XXXX XXXX XXXX 9876")],
            [(40, "Statement period"), (400, "01 NOV 2026 - 30 NOV 2026")], [(40, "Previous balance"), (470, "0.00")],
            [(40, "Purchases"), (470, "640.00")], [(40, "Payments"), (470, "0.00")], [(40, "Refunds and credits"), (470, "0.00")],
            [(40, "Total payment due"), (470, "640.00")], [(40, "Page 1 of 1")],
            [(40, "Date"), (110, "Transaction details"), (460, "Amount (INR)")],
            [(40, "08NOV"), (110, "BLUE TOKAI COFFEE"), (470, "640.00")],
        ]
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842), format: format).pdfData { context in
            context.beginPage()
            for (index, line) in lines.enumerated() {
                for (x, text) in line {
                    (text as NSString).draw(
                        at: CGPoint(x: x, y: 40 + Double(index) * 18), withAttributes: [.font: UIFont.systemFont(ofSize: 9)]
                    )
                }
            }
        }
    }
}
#endif
