import Foundation
import SwiftData

// Exercise the dependency's actual ingest and SwiftData write with fictitious inputs.
// This is a macOS harness. It cannot exercise a real Wallet tap or Shortcuts.
@main struct WalletProbe {
    @MainActor static func main() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let store = try ModelContainer(for: AppSettings.self, Transaction.self, Category.self,
                                       MerchantMapping.self, RecurringRule.self, SmsTemplate.self,
                                       configurations: config)
        let db = store.mainContext
        db.insert(AppSettings(baseCurrencyCode: "INR"))
        try db.save()
        let samples = ["1,23,456.78", "₹1,23,456.78", "INR 425.50", "−425.50",
                       "425.50 INR", "500.00 USD", "", "100.00", "100.00"]
        for (i, amount) in samples.enumerated() {
            let place = i >= samples.count - 2 ? "Demo Cafe" : "Demo \(i)"
            let outcome = await IngestWalletTransactionIntent.ingest(
                merchant: place, amount: amount, currencyCode: nil, into: db)
            let rows = try db.fetch(FetchDescriptor<Transaction>())
            let posted = rows.filter { !$0.isPending && $0.merchant == place }
            let value = posted.first.map { "\($0.type) \($0.originalAmount) \($0.currencyCode)" } ?? "no expense"
            print("[\(amount)] -> \(value), draft=\(outcome.parkedAsDraft), matching ledger rows=\(posted.count)")
        }
        let anchor = DuplicateDetector.Row(amount: 100, currency: "INR", date: .now,
                                            source: "applePay", isPending: false, key: "A")
        for (source, minutes) in [("sms", 10), ("sms", 16), ("email", 59), ("email", 61)] {
            let candidate = DuplicateDetector.Row(amount: 100, currency: "INR",
                date: anchor.date.addingTimeInterval(Double(minutes * 60)),
                source: source, isPending: true, key: "B")
            let flagged = DuplicateDetector.isSuspectedDuplicateThreeWay(draft: candidate, against: [anchor])
            print("Same INR 100, \(source) +\(minutes)m -> suspected duplicate=\(flagged)")
        }
    }
}
