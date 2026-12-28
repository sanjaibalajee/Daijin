#if DEBUG
import DaijinCore
import Foundation

extension GmailModel {
    /// A pretend mailbox for UI tests and screenshots. Every message is
    /// synthetic, and nothing touches the network. Release builds leave it out.
    static func rehearsal(_ name: String) -> GmailModel {
        let gmail = ScriptedGmail(messages: messages(name), delay: .milliseconds(name == "slow" ? 700 : 30))
        let isReady = Task {
            switch name {
            case "expiring":
                // Works for the first look, then Google withdraws access.
                await gmail.fail { call, index in index > 8 ? GmailError.accessExpired : nil }
            case "offline":
                await gmail.fail { _, _ in GmailError.offline }
            case "refused":
                await gmail.failConnecting(with: GmailError.accessMissing)
            default: break
            }
        }
        return GmailModel(authorizer: name.isEmpty ? nil : Rehearsed(gmail: gmail, isReady: isReady)) { _ in gmail }
    }

    /// Waits for the script to be in place before anything can connect.
    private struct Rehearsed: GmailAuthorizing {
        var gmail: ScriptedGmail
        var isReady: Task<Void, Never>

        func connect(expecting expected: GmailAccount?) async throws -> GmailAccount {
            await isReady.value
            // Signing in again is what fixes access that ended.
            if expected != nil { await gmail.fail(nil) }
            return try await gmail.connect(expecting: expected)
        }
        func accessToken(for accountID: String) async throws -> String { try await gmail.accessToken(for: accountID) }
        func revoke() async throws { try await gmail.revoke() }
    }

    private static func messages(_ name: String) -> [GmailMessage] {
        switch name {
        case "empty", "", "refused": []
        case "adverts": [message(1, hoursAgo: 30, "Get INR 500 cashback this weekend. T&C apply.")]
        case "signed": signed
        case "cards": cards
        case "overdue": overdue
        case "people": people
        case "slow": (0..<80).map { axisCard($0, hoursAgo: Double($0) * 6 + 5, "INR \($0 + 100).00", "SHOP \($0)") }
        default: alerts
        }
    }

    private static let alerts: [GmailMessage] = [
        axisCard(1, hoursAgo: 3, "INR 480.00", "BLUE TOKAI COFFEE"),
        axisCard(2, hoursAgo: 27, "INR 1,299.00", "DECATHLON"),
        axisCard(3, hoursAgo: 50, "INR 618.00", "SWIGGY"),
        hsbc(4, hoursAgo: 76, "INR 2,450.00", "SRI BALAJI ENTPR"),
        message(5, hoursAgo: 77, "482913 is your OTP for a transaction of INR 2,450.00."),
        message(6, hoursAgo: 100, "INR 899.00 has been credited to your Axis Bank Credit Card no. XX4321 towards refund from MYNTRA on \(stamp(100, " "))."),
        message(7, hoursAgo: 120, "Your transaction of INR 1,850.00 at BOOKMYSHOW on your Axis Bank Credit Card no. XX4321 on \(stamp(120, " ")) has been declined."),
        axisCard(8, hoursAgo: 200, "INR 3,140.50", "BIGBASKET"),
    ]

    /// Straight from the bank, in the layouts it uses now. The last three came
    /// without its signature.
    private static let signed: [GmailMessage] = [
        axisSummary(1, hoursAgo: 2, "480.00", "BLUE TOKAI COFFEE"),
        axisUPI(2, hoursAgo: 5, "96.00", "P2M", "LAKSHMI STORES"),
        axisSummary(3, hoursAgo: 26, "1,299.00", "DECATHLON"),
        axisUPI(4, hoursAgo: 30, "1,250.00", "P2A", "ANANYA RAO"),
        axisSummary(5, hoursAgo: 49, "618.00", "SWIGGY", isSigned: false),
        axisUPI(6, hoursAgo: 53, "240.00", "P2M", "SRI BALAJI ENTPR", isSigned: false),
        axisSummary(7, hoursAgo: 74, "3,140.50", "BIGBASKET", isSigned: false),
    ]

    /// A card's payments with its limit, last month's statement and this month's,
    /// and the bank paying the first one.
    private static let cards: [GmailMessage] = [
        axisSummary(1, hoursAgo: 2, "480.00", "BLUE TOKAI COFFEE"),
        axisSummary(3, hoursAgo: 26, "1,299.00", "DECATHLON"),
        axisStatement(8, daysAgo: 4, total: "12400.50", minimum: "620", dueInDays: 14),
        axisStatement(9, daysAgo: 24, total: "8150", minimum: "408", dueInDays: -6),
        fromAxis(10, hoursAgo: 24 * 8, isSigned: true, """
            We wish to inform you that your A/c no. XX0043 has been debited with INR 8150.00 on \(stamp(24 * 8, " ")) IST by CreditCard Payment XX 4321.
            """),
    ]

    /// A bill whose day has passed, and nothing that says it was paid.
    private static let overdue: [GmailMessage] = [
        axisSummary(1, hoursAgo: 2, "480.00", "BLUE TOKAI COFFEE"),
        axisSummary(3, hoursAgo: 26, "1,299.00", "DECATHLON"),
        axisStatement(9, daysAgo: 24, total: "8150", minimum: "408", dueInDays: -6),
    ]

    /// Mostly payments to people, which only the user can tell from transfers.
    private static let people: [GmailMessage] = [
        axisUPI(1, hoursAgo: 3, "350.00", "P2A", "ANANYA RAO"),
        axisUPI(2, hoursAgo: 28, "1,200.00", "P2A", "KIRAN SHETTY"),
        axisUPI(3, hoursAgo: 52, "96.00", "P2M", "LAKSHMI STORES"),
        axisUPI(4, hoursAgo: 75, "5,000.00", "P2A", "MEERA IYER"),
        axisUPI(5, hoursAgo: 99, "80.00", "P2A", "RAFIQ AHMED"),
    ]

    private static func axisStatement(_ id: Int, daysAgo: Double, total: String, minimum: String, dueInDays: Double) -> GmailMessage {
        fromAxis(id, hoursAgo: daysAgo * 24, isSigned: true, subject: "Your Axis Bank Select Credit Card Statement ending XX21", """
            Dear Customer, Please find enclosed your credit card statement.
            Total Amount Due INR
            Minimum Amount Due (INR)
            Payment Due Date (DD-MM-YYYY)
            \(total) Dr
            \(minimum) Dr
            \(stamp(-dueInDays * 24, " ").prefix(10).replacing("-", with: "/"))
            """)
    }

    private static func axisSummary(_ id: Int, hoursAgo: Double, _ amount: String, _ shop: String, isSigned: Bool = true) -> GmailMessage {
        fromAxis(id, hoursAgo: hoursAgo, isSigned: isSigned, """
            Here's the summary of your Axis Bank Credit Card Transaction:
            Transaction Amount: INR \(amount)
            Merchant Name: \(shop)
            Axis Bank Credit Card No. XX4321
            Date & Time: \(stamp(hoursAgo, ", ")) IST
            Available Limit*: INR 1,62,000.00
            Total Credit Limit*: INR 2,00,000.00
            """)
    }

    private static func axisUPI(_ id: Int, hoursAgo: Double, _ amount: String, _ way: String, _ payee: String, isSigned: Bool = true) -> GmailMessage {
        fromAxis(id, hoursAgo: hoursAgo, isSigned: isSigned, """
            Here's the summary of your transaction:
            Amount Debited: INR \(amount)
            Account Number: XX0043
            Date & Time: \(stamp(hoursAgo, ", ")) IST
            Transaction Info: UPI/\(way)/61234567890\(id)/\(payee)
            """)
    }

    private static func fromAxis(_ id: Int, hoursAgo: Double, isSigned: Bool, subject: String = "Transaction alert", _ text: String) -> GmailMessage {
        GmailMessage(
            scripted: "signed-\(id)", from: "Axis Bank Alerts <alerts@axis.bank.in>", subject: subject,
            authentication: isSigned ? "mx.google.com; dkim=pass header.i=@axis.bank.in" : nil,
            plain: text, receivedAt: Date.now - hoursAgo * 3600 + 30
        )
    }

    private static func axisCard(_ id: Int, hoursAgo: Double, _ amount: String, _ shop: String) -> GmailMessage {
        message(id, hoursAgo: hoursAgo, "Thank you for using your Card no. XX4321 for \(amount) at \(shop) on \(stamp(hoursAgo, " ")) IST.")
    }

    private static func hsbc(_ id: Int, hoursAgo: Double, _ amount: String, _ shop: String) -> GmailMessage {
        message(id, hoursAgo: hoursAgo, from: "alerts@mail.hsbc.co.in", "Your HSBC Credit Card no ending with 9876,has been used for \(amount) for payment to \(shop) on \(stamp(hoursAgo, " at ")).")
    }

    private static func message(_ id: Int, hoursAgo: Double, from sender: String = "alerts@axisbank.com", _ text: String) -> GmailMessage {
        GmailMessage(
            scripted: "rehearsal-\(id)", from: "Me <someone@icloud.com>", subject: "Fwd: Transaction alert",
            plain: "Begin forwarded message:\n\nFrom: Bank <\(sender)>\nSubject: Transaction alert\n\n\(text)",
            receivedAt: Date.now - hoursAgo * 3600 + 30
        )
    }

    private static func stamp(_ hoursAgo: Double, _ separator: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")
        formatter.dateFormat = "dd-MM-yyyy'\(separator)'HH:mm:ss"
        return formatter.string(from: Date.now - hoursAgo * 3600)
    }
}
#endif
