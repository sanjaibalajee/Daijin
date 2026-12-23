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
    public var searchText: String
    /// Categories counted by the weekly flexible limit. Uncategorized purchases
    /// count, payments that may be transfers do not.
    public var flexibleOnly: Bool

    public init(
        interval: DateInterval? = nil,
        category: CategoryMatch? = nil,
        accountID: Account.ID? = nil,
        paymentMethod: LedgerEntry.PaymentMethod? = nil,
        searchText: String = "",
        flexibleOnly: Bool = false
    ) {
        self.interval = interval
        self.category = category
        self.accountID = accountID
        self.paymentMethod = paymentMethod
        self.searchText = searchText
        self.flexibleOnly = flexibleOnly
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
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            let pattern = "%\(Self.escapedForLike(search))%"
            conditions.append("(e.merchantName LIKE \(pattern) ESCAPE '\\' OR e.note LIKE \(pattern) ESCAPE '\\')")
        }
        if flexibleOnly {
            conditions.append("""
                e.kind <> 'unresolved' AND (
                    e.categoryID IS NULL
                    OR EXISTS (SELECT 1 FROM category c WHERE c.id = e.categoryID AND c.isFlexible)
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
extension LedgerEntry.Kind: DatabaseValueConvertible {}
extension LedgerEntry.Lifecycle: DatabaseValueConvertible {}
