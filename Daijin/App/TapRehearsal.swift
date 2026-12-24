#if DEBUG
import DaijinCore
import Foundation
import notify

/// Lets a UI test run the real Shortcuts actions inside the app. The test posts a
/// signal and hears back whether the action succeeded. Everything in here is made
/// up. Exists only in debug builds, and only on a test's throwaway ledger.
enum TapRehearsal: String, CaseIterable {
    case full, noAmount = "no-amount"
    /// Saved, but the ledger can't be opened: what happens on a locked iPhone.
    case locked
    case sms, smsNow = "sms-now", smsPerson = "sms-person", smsCode = "sms-code", smsUnread = "sms-unread", smsRefund = "sms-refund"
    case smsLocked = "sms-locked"
    case mail
    case walletNotice = "wallet-notice", bankNotice = "bank-notice", noticeOffer = "notice-offer", noticeUnread = "notice-unread"

    static func listen(for app: AppModel) {
        guard ProcessInfo.processInfo.environment["DAIJIN_TEST_LEDGER"] != nil else { return }
        for rehearsal in allCases {
            var token: Int32 = 0
            notify_register_dispatch("dev.daijin.uitests.tap.\(rehearsal.rawValue)", &token, .main) { _ in
                Task { @MainActor in
                    do {
                        try await rehearsal.run(app)
                        notify_post("dev.daijin.uitests.saved")
                    } catch {
                        notify_post("dev.daijin.uitests.refused")
                    }
                }
            }
        }
    }

    private func run(_ app: AppModel) async throws {
        let day = Self.today
        let card = "Spent INR 425\nAxis Bank Card no. XX4321\n\(day) 00:05:22 IST\nTHIRD WAVE COFFEE\nAvl Limit: INR 88000"
        switch self {
        case .full: try await tap("₹425.00", "Third Wave Coffee", "Axis Bank Credit Card", app)
        case .noAmount: try await tap(nil, "Blue Tokai", nil, app)
        case .locked: try app.wallet.save(amount: "₹425.00", merchant: "Third Wave Coffee", card: nil, time: nil)
        case .sms: try await message(card, app)
        case .smsPerson: try await message("INR 500.00 debited A/c no. XX0043 \(day), 00:06:05 UPI/P2A/612345678901/ANANYA RAO Axis Bank", app)
        case .smsCode: try await message("123456 is your OTP for INR 425.00 at THIRD WAVE COFFEE. Axis Bank", app)
        case .smsUnread: try await message("INR 700.00 was debited somehow. Axis Bank", app)
        case .smsRefund:
            try await message("INR 100.00 refund credited to your Axis Bank Credit Card XX4321 from THIRD WAVE COFFEE on \(day) 00:09:00.", app)
        case .smsLocked: _ = try app.sms.save { BankDelivery.sms(card, sender: nil, receivedAt: $0) }
        case .mail:
            let intent = AddBankEmailIntent()
            intent.app = app
            intent.sender = "Axis Bank Alerts <alerts@axisbank.com>"
            intent.body = "Thank you for using your Card no. XX4321 for INR 425.00 at THIRD WAVE COFFEE on \(day) 00:05:22 IST."
            _ = try await intent.perform()
        case .walletNotice: try await notice("Third Wave Coffee", "₹425.00\nAxis Bank •••• 4321", app)
        case .noticeOffer: try await notice("Wallet", "Get 5% cashback up to ₹100 with Apple Pay", app)
        case .noticeUnread: try await notice("Zomato", "Transaction", app)
        case .bankNotice:
            let intent = AddBankNotificationIntent()
            intent.app = app
            intent.heading = "Axis Bank"
            intent.body = Self.cardNow
            _ = try await intent.perform()
        case .smsNow: try await message(Self.cardNow, app)
        }
    }

    private func notice(_ title: String, _ body: String, _ app: AppModel) async throws {
        let intent = AddWalletNotificationIntent()
        intent.app = app
        intent.heading = title
        intent.body = body
        _ = try await intent.perform()
    }

    private func tap(_ amount: String?, _ merchant: String, _ card: String?, _ app: AppModel) async throws {
        let intent = RecordWalletTapIntent()
        // The system fills this in when it runs the action itself.
        intent.app = app
        intent.amount = amount
        intent.merchant = merchant
        intent.card = card
        _ = try await intent.perform()
    }

    private func message(_ text: String, _ app: AppModel) async throws {
        let intent = AddBankSMSIntent()
        intent.app = app
        intent.message = text
        _ = try await intent.perform()
    }

    /// The payment `walletNotice` is about, which has no time of its own.
    private static var cardNow: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")
        formatter.dateFormat = "dd-MM-yyyy HH:mm:ss"
        return "Spent INR 425\nAxis Bank Card no. XX4321\n\(formatter.string(from: .now)) IST\nTHIRD WAVE COFFEE\nAvl Limit: INR 88000"
    }

    /// The times above are just after midnight, so they are never in the future.
    private static var today: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Kolkata")
        formatter.dateFormat = "dd-MM-yyyy"
        return formatter.string(from: .now)
    }
}
#endif
