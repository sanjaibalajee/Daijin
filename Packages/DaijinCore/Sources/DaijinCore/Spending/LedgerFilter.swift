import Foundation
import GRDB

/// Narrows the ledger. Activity rows and spending totals accept the same
/// filter, so a list and the total above it can never disagree.
public struct LedgerFilter: Hashable, Sendable {
    public enum CategoryMatch: Hashable, Sendable {
        case category(SpendingCategory.ID)
        case uncategorized
    }

    /// Half-open: includes `start`, excludes `end`.
    public var interval: DateInterval?
    public var category: CategoryMatch?
    public var accountID: Account.ID?
    public var paymentMethod: LedgerEntry.PaymentMethod?
    /// The kind of account that paid. With `.card`, a credit or a debit card.
    public var accountKind: Account.Kind?
    /// How it was paid, by account and method together.
    public var way: PaymentWay?
    public var searchText: String
    /// One shop, by `MerchantIdentity.key`. A refund belongs to the shop it was
    /// linked to, whatever the bank called it.
    public var merchantKey: String?
    /// `false` for only payments that may still be a transfer, `true` for all
    /// the others.
    public var isDecided: Bool?
    /// Categories counted by the weekly flexible limit. Uncategorized purchases
    /// count, payments that may be transfers do not.
    public var flexibleOnly: Bool
    /// Only the entries that paid for these visits, and the refunds tied to
    /// those entries. An entry behind two of them is still one entry.
    public var visitIDs: Set<Visit.ID>?

    public init(
        interval: DateInterval? = nil,
        category: CategoryMatch? = nil,
        accountID: Account.ID? = nil,
        paymentMethod: LedgerEntry.PaymentMethod? = nil,
        accountKind: Account.Kind? = nil,
        way: PaymentWay? = nil,
        searchText: String = "",
        merchantKey: String? = nil,
        isDecided: Bool? = nil,
        flexibleOnly: Bool = false,
        visitIDs: Set<Visit.ID>? = nil
    ) {
        self.interval = interval
        self.category = category
        self.accountID = accountID
        self.paymentMethod = paymentMethod
        self.accountKind = accountKind
        self.way = way
        self.searchText = searchText
        self.merchantKey = merchantKey
        self.isDecided = isDecided
        self.flexibleOnly = flexibleOnly
        self.visitIDs = visitIDs
    }

    public static let everything = LedgerFilter()

    /// Conditions on the `ledgerEntry` table aliased as `e`.
    var condition: SQL {
        var conditions: [SQL] = ["1"]
        if let interval {
            conditions.append("e.occurredAt >= \(interval.start) AND e.occurredAt < \(interval.end)")
        }
        switch category {
        case .category(let id):
            conditions.append("e.categoryID = \(id)")
        case .uncategorized:
            conditions.append("e.categoryID IS NULL AND e.kind IN ('purchase', 'fee', 'refund', 'unresolved')")
        case nil:
            break
        }
        if let accountID {
            conditions.append("e.accountID = \(accountID)")
        }
        if let paymentMethod {
            conditions.append("e.paymentMethod = \(paymentMethod)")
        }
        if let accountKind {
            conditions.append("EXISTS (SELECT 1 FROM account a WHERE a.id = e.accountID AND a.kind = \(accountKind))")
        }
        if let way {
            conditions.append("\(PaymentWay.sql) = \(way)")
        }
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            let pattern = "%\(Self.escapedForLike(search))%"
            conditions.append("(e.merchantName LIKE \(pattern) ESCAPE '\\' OR e.note LIKE \(pattern) ESCAPE '\\')")
        }
        if let merchantKey {
            conditions.append("\(SpendingLedger.shop) = \(merchantKey)")
        }
        if let isDecided {
            conditions.append(isDecided ? "e.kind <> 'unresolved'" : "e.kind = 'unresolved'")
        }
        if flexibleOnly {
            conditions.append("""
                e.kind <> 'unresolved' AND (
                    e.categoryID IS NULL
                    OR EXISTS (SELECT 1 FROM category c WHERE c.id = e.categoryID AND c.isFlexible)
                )
                """)
        }
        if let visitIDs {
            let ids = visitIDs.sorted { $0.rawValue < $1.rawValue }
            // A refund is an entry of its own, tied to the purchase it gives back.
            // Left out, a dinner refunded in full would still count on its place.
            conditions.append(ids.isEmpty ? "0" : """
                e.id IN (SELECT entryID FROM visitLink WHERE visitID IN \(ids))
                OR e.id IN (
                    SELECT r.fromEntryID FROM entryLink r
                    WHERE r.kind = 'refundOf' AND r.state = 'accepted'
                        AND r.toEntryID IN (SELECT entryID FROM visitLink WHERE visitID IN \(ids))
                )
                """)
        }
        return conditions.map { "(\($0))" as SQL }.joined(separator: " AND ")
    }

    private static func escapedForLike(_ text: String) -> String {
        text.replacing("\\", with: "\\\\").replacing("%", with: "\\%").replacing("_", with: "\\_")
    }
}

extension LedgerEntry.PaymentMethod: DatabaseValueConvertible {}
extension Account.Kind: DatabaseValueConvertible {}
extension LedgerEntry.Kind: DatabaseValueConvertible {}
extension LedgerEntry.Lifecycle: DatabaseValueConvertible {}
