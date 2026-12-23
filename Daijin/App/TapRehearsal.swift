#if DEBUG
import Foundation
import notify

/// Lets a UI test run the real "Record Wallet tap" action inside the app. The
/// test posts a signal and hears back whether the action succeeded.
/// Exists only in debug builds, and only on a test's throwaway ledger.
enum TapRehearsal: String, CaseIterable {
    case full, noAmount = "no-amount"
    /// Saved, but the ledger can't be opened: what happens on a locked iPhone.
    case locked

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
        let intent = RecordWalletTapIntent()
        // The system fills this in when it runs the action itself.
        intent.app = app
        switch self {
        case .full:
            intent.amount = "₹425.00"
            intent.merchant = "Third Wave Coffee"
            intent.card = "Axis Bank Credit Card"
        case .noAmount:
            intent.merchant = "Blue Tokai"
        case .locked:
            return try app.wallet.save(amount: "₹425.00", merchant: "Third Wave Coffee", card: nil, time: nil)
        }
        _ = try await intent.perform()
    }
}
#endif
