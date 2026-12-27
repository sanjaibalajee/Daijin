import Foundation
import GRDB

extension LedgerStore {
    private static let day: TimeInterval = 86_400
    /// A one-off is at least this much, and this many times the usual purchase.
    private static let smallestLarge: Int64 = 1_000_00
    private static let largeFactor: Int64 = 5
    /// Without this many purchases to go by, nothing is unusual.
    private static let fewestForUsual = 10

    /// One row per shop for the confirmed lines, the most first.
    ///
    /// - Parameter pastLines: Everything spent in a stretch of time, newest first.
    static func merchants(
        lines: [SpendingLine], in interval: DateInterval, pastLines: (DateInterval) throws -> [SpendingLine]
    ) throws -> [MerchantSpending] {
        let counted = lines.filter { $0.confirmedMinor != 0 }
        guard !counted.isEmpty else { return [] }
        // Far enough back to notice something that comes once a year.
        let history = try pastLines(DateInterval(start: interval.start - 400 * day, end: interval.end))
            .filter { $0.kind == .fee || $0.isPurchase }
        let past = Dictionary(grouping: history, by: \.merchantKey)
        let commitments = Set(past.filter { isCommitment($0.value, in: interval) }.keys)

        let recent = history.filter { $0.isPurchase && $0.occurredAt >= interval.start - 90 * day && !commitments.contains($0.merchantKey) }
        let amounts = recent.map(\.confirmedMinor).sorted()
        let usual = amounts.count >= fewestForUsual ? amounts[(amounts.count - 1) / 2] : nil
        func isLarge(_ line: SpendingLine) -> Bool {
            guard let usual, line.isPurchase, line.confirmedMinor >= max(smallestLarge, usual * largeFactor) else { return false }
            // The weekly shop is large every week, and so is no exception.
            return !(past[line.merchantKey] ?? []).contains { $0.entryID != line.entryID && $0.confirmedMinor * 2 >= line.confirmedMinor }
        }

        return try Dictionary(grouping: counted, by: \.merchantKey).map { key, group in
            let purchases = group.filter(\.isPurchase)
            // Lines come newest first. A refund may be worded differently.
            let name = (purchases.first ?? past[key]?.first ?? group[0]).merchantName
            let isCommitment = commitments.contains(key) || group.allSatisfy { $0.kind == .fee }
            let isUnnamed = key.isEmpty || MerchantIdentity(name: name).isGateway
            let large = isCommitment || isUnnamed ? 0 : purchases.count(where: isLarge)
            return MerchantSpending(
                key: key, name: name,
                kind: isUnnamed ? .unnamed : isCommitment ? .commitment : large > 0 && purchases.count == 1 ? .oneOff : .habit,
                purchases: purchases.count, spent: try Money.sum(purchases.map(\.confirmed)),
                total: try Money.sum(group.map(\.confirmed)), unusuallyLarge: large
            )
        }
        .sorted { ($1.total.minorUnits, $0.name, $0.key) < ($0.total.minorUnits, $1.name, $1.key) }
    }

    /// The lines of a stretch of time from those read last, while nothing was
    /// written since. Stepping from month to month asks for much the same ones.
    func pastLines(_ db: Database, in interval: DateInterval) throws -> [SpendingLine] {
        let writes = db.totalChangesCount
        var past = pastSpending.withLock { $0 }
        if past?.writes != writes || past.map({ $0.start > interval.start }) != false {
            // A little further back, for the months before this one.
            let start = interval.start - 100 * Self.day
            let filter = LedgerFilter(interval: DateInterval(start: start, end: .distantFuture))
            let fresh = PastSpending(writes: writes, start: start, lines: try SpendingLedger.fetchLines(db, matching: filter))
            pastSpending.withLock { $0 = fresh }
            past = fresh
        }
        return (past?.lines ?? []).filter { $0.occurredAt >= interval.start && $0.occurredAt < interval.end }
    }

    /// Rent, bills, insurance and yearly renewals: decided once, not a habit.
    private static func isCommitment(_ lines: [SpendingLine], in interval: DateInterval) -> Bool {
        guard let latest = lines.first, !latest.merchantKey.isEmpty else { return false }
        if lines.allSatisfy({ $0.kind == .fee }) { return true }
        // Most of its purchases, so that one filed elsewhere doesn't move the shop.
        let settled = [SpendingCategory.home, SpendingCategory.bills, SpendingCategory.fees]
        if lines.count(where: { $0.categoryID.map(settled.contains) ?? false }) * 2 > lines.count { return true }
        let words = Set(latest.merchantName.lowercased().split { !$0.isLetter }.map(String.init))
        if !words.isDisjoint(with: ["insurance", "assurance", "lic", "renewal", "annual", "yearly"]) { return true }
        // Once now and once about a year ago, with nothing in between.
        guard lines.count == 2, latest.occurredAt >= interval.start else { return false }
        return (330...400).contains(Int(latest.occurredAt.timeIntervalSince(lines[1].occurredAt) / day))
    }
}

/// Everything spent since a moment, as it stood after so many writes.
struct PastSpending: Sendable {
    var writes: Int
    var start: Date
    /// Newest first.
    var lines: [SpendingLine]
}
