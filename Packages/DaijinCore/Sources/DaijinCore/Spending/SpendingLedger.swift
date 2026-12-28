import Foundation
import GRDB

/// Spending in two parts that are never added together silently.
public struct SpendingTotal: Hashable, Sendable {
    /// Confirmed purchases and fees, less confirmed refunds.
    public var confirmed: Money
    /// Purchases still waiting for the issuer, and payments the user has not
    /// identified yet.
    public var awaiting: Money

    public static let zero = SpendingTotal(confirmed: .zero, awaiting: .zero)

    public init(confirmed: Money, awaiting: Money) {
        self.confirmed = confirmed
        self.awaiting = awaiting
    }
}

/// What one entry contributes to spending.
struct SpendingLine: Decodable, FetchableRecord, Sendable {
    var entryID: LedgerEntry.ID
    var occurredAt: Date
    var categoryID: SpendingCategory.ID?
    var confirmedMinor: Int64
    var awaitingMinor: Int64
    /// May turn out to be a transfer.
    var isUndecided: Bool
    var kind: LedgerEntry.Kind
    /// `SpendingLedger.shop`.
    var merchantKey: String
    var merchantName: String
    var accountID: Account.ID
    var way: PaymentWay

    var isPurchase: Bool { kind == .purchase && confirmedMinor > 0 }

    var confirmed: Money { .inr(paise: confirmedMinor) }
    var awaiting: Money { .inr(paise: awaitingMinor) }
}

/// The only definition of spending in Daijin.
///
/// Today, Activity, the weekly limit and insights all read `lines(matching:)`.
/// Card repayments, own transfers and income are movements; failed and
/// scheduled entries add zero; an amount in another currency stays out until
/// it has a rupee settlement.
enum SpendingLedger {
    /// The shop an entry belongs to: its own, or that of the purchase it refunds.
    static let shop: SQL = """
        COALESCE((
            SELECT p.merchantKey FROM entryLink l JOIN ledgerEntry p ON p.id = l.toEntryID
            WHERE l.kind = 'refundOf' AND l.state = 'accepted' AND l.fromEntryID = e.id AND p.merchantKey <> ''
            ORDER BY l.createdAt LIMIT 1
        ), e.merchantKey)
        """

    static func lines(matching filter: LedgerFilter) -> SQL {
        """
        SELECT
            e.id AS entryID,
            e.occurredAt AS occurredAt,
            e.categoryID AS categoryID,
            CASE WHEN e.kind IN ('purchase', 'fee', 'refund') AND e.lifecycle IN ('confirmed', 'posted')
                THEN -e.amountMinor ELSE 0 END AS confirmedMinor,
            CASE WHEN (e.kind IN ('purchase', 'fee') AND e.lifecycle = 'provisional')
                    OR (e.kind = 'unresolved' AND e.lifecycle IN ('provisional', 'confirmed', 'posted'))
                THEN -e.amountMinor ELSE 0 END AS awaitingMinor,
            e.kind = 'unresolved' AS isUndecided,
            e.kind AS kind,
            \(shop) AS merchantKey,
            e.merchantName AS merchantName,
            e.accountID AS accountID,
            \(PaymentWay.sql) AS way
        FROM ledgerEntry e
        WHERE e.currencyCode = 'INR'
            AND e.kind IN ('purchase', 'fee', 'refund', 'unresolved')
            AND e.lifecycle IN ('provisional', 'confirmed', 'posted')
            AND \(filter.condition)
        """
    }

    static func fetchLines(_ db: Database, matching filter: LedgerFilter) throws -> [SpendingLine] {
        try SQLRequest<SpendingLine>(literal: "\(lines(matching: filter)) ORDER BY e.occurredAt DESC, e.id").fetchAll(db)
    }

    static func total(_ db: Database, matching filter: LedgerFilter) throws -> SpendingTotal {
        // SUM over integers stays exact and raises an error on overflow.
        let request: SQLRequest<Row> = """
            SELECT COALESCE(SUM(confirmedMinor), 0) AS confirmed, COALESCE(SUM(awaitingMinor), 0) AS awaiting
            FROM (\(lines(matching: filter)))
            """
        guard let row = try request.fetchOne(db) else { return .zero }
        return SpendingTotal(confirmed: .inr(paise: row["confirmed"]), awaiting: .inr(paise: row["awaiting"]))
    }

    static func total(of lines: some Sequence<SpendingLine>) throws -> SpendingTotal {
        SpendingTotal(
            confirmed: try Money.sum(lines.map(\.confirmed)),
            awaiting: try Money.sum(lines.map(\.awaiting))
        )
    }
}

extension LedgerStore {
    /// The shared spending total for any slice of the ledger.
    public func spending(matching filter: LedgerFilter = .everything) async throws -> SpendingTotal {
        try await writer.read { db in try SpendingLedger.total(db, matching: filter) }
    }
}
