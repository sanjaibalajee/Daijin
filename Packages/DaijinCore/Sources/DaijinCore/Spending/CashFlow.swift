import Foundation
import GRDB

/// Money that came in and went out in one period. Not a spending total: what
/// went out is `SpendingLedger`'s own figure, repeated here beside the rest.
public struct CashFlow: Hashable, Sendable {
    /// Received and confirmed. Refunds lower spending instead, and money moved
    /// between the user's own accounts or onto a card never came in.
    public var arrived: Money
    /// Received, and waiting for the user or the bank to confirm it.
    public var arriving: Money
    public var spent: SpendingTotal
    /// Paid towards credit cards. What the cards bought is already in `spent`.
    public var cardBills: Money

    public static let zero = CashFlow(arrived: .zero, arriving: .zero, spent: .zero, cardBills: .zero)

    /// Below zero when more went out than came in.
    public var difference: Money { (try? arrived.subtracting(spent.confirmed)) ?? .zero }
    public var hasMoneyIn: Bool { !arrived.isZero || !arriving.isZero }

    static func fetch(_ db: Database, in interval: DateInterval, spent: SpendingTotal) throws -> CashFlow {
        let request: SQLRequest<Row> = """
            SELECT
                COALESCE(SUM(CASE WHEN e.kind = 'income' AND e.lifecycle <> 'provisional' THEN e.amountMinor END), 0) AS arrived,
                COALESCE(SUM(CASE WHEN e.kind = 'income' AND e.lifecycle = 'provisional' THEN e.amountMinor END), 0) AS arriving,
                COALESCE(SUM(CASE WHEN \(isBillPayment) THEN ABS(e.amountMinor) END), 0) AS cardBills
            FROM ledgerEntry e
            WHERE e.currencyCode = 'INR' AND e.kind IN ('income', 'cardRepayment')
                AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
                AND e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end)
            """
        guard let row = try request.fetchOne(db) else { return .zero }
        return CashFlow(
            arrived: .inr(paise: row["arrived"]), arriving: .inr(paise: row["arriving"]), spent: spent,
            cardBills: .inr(paise: row["cardBills"])
        )
    }

    /// A repayment has a side at the bank and one at the card. Once both are
    /// known for sure, only the bank's counts. Two that may be one count once.
    static let isBillPayment: SQL = """
        (e.kind = 'cardRepayment' AND e.lifecycle IN ('confirmed', 'posted') AND NOT EXISTS (
            SELECT 1 FROM entryLink l JOIN ledgerEntry b ON b.id = l.fromEntryID
            WHERE l.kind = 'transferCounterpart' AND l.toEntryID = e.id AND b.lifecycle IN ('confirmed', 'posted')
        ) AND NOT EXISTS (
            SELECT 1 FROM entryLink l JOIN ledgerEntry d ON d.id IN (l.fromEntryID, l.toEntryID) AND d.id < e.id
            WHERE \(sql: LedgerStore.isOpenDuplicate) AND e.id IN (l.fromEntryID, l.toEntryID)
                AND d.kind = 'cardRepayment' AND d.lifecycle IN ('confirmed', 'posted')
        ))
        """
}

/// One period of a longer history.
public struct PeriodFlow: Identifiable, Hashable, Sendable {
    public var period: SpendingPeriod
    public var flow: CashFlow
    /// The ledger began inside this period, so its figures are short.
    public var isPartial: Bool
    public var id: Date { period.interval.start }
}

extension LedgerStore {
    /// Money in and out for up to `count` periods ending with `period`, oldest
    /// first. Starts no earlier than the ledger does.
    public func history(through period: SpendingPeriod, count: Int = 6, calendar: Calendar) async throws -> [PeriodFlow] {
        try await writer.read { db in
            guard let first = try Self.firstRecorded(db) else { return [] }
            var flows: [PeriodFlow] = []
            var period = period
            while flows.count < count, period.interval.end > first {
                let spent = try SpendingLedger.total(db, matching: LedgerFilter(interval: period.interval))
                flows.append(PeriodFlow(
                    period: period,
                    flow: try CashFlow.fetch(db, in: period.interval, spent: spent),
                    isPartial: calendar.startOfDay(for: first) > period.interval.start
                ))
                period = period.previous(calendar)
            }
            return flows.reversed()
        }
    }

    /// The entries behind `CashFlow.arrived` and `arriving`, newest first.
    public func moneyInRows(in interval: DateInterval) async throws -> [EntryRow] {
        try await writer.read { db in
            try Self.rows(db, where: """
                e.kind = 'income' AND e.currencyCode = 'INR' AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
                AND e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end)
                """)
        }
    }

    /// The entries behind `CashFlow.cardBills`, newest first.
    public func billPaymentRows(in interval: DateInterval) async throws -> [EntryRow] {
        try await writer.read { db in
            try Self.rows(db, where: """
                \(CashFlow.isBillPayment) AND e.currencyCode = 'INR'
                AND e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end)
                """)
        }
    }
}
