import Foundation
import GRDB

/// Decides a category when the user has not: confirmed rule, then a shop or
/// kind of shop Daijin knows, then nothing, which sends the entry to Review.
enum CategoryResolver {
    struct Decision: Equatable {
        var categoryID: SpendingCategory.ID?
        var source: LedgerEntry.CategorySource?
    }

    static func decide(_ db: Database, for merchant: MerchantIdentity) throws -> Decision {
        if merchant.canBeRemembered, let rule = try MerchantRule.fetchOne(db, key: merchant.key) {
            return Decision(categoryID: rule.categoryID, source: .rule)
        }
        if let known = merchant.knownCategoryID {
            return Decision(categoryID: known, source: .alias)
        }
        return Decision(categoryID: nil, source: nil)
    }
}

extension LedgerStore {
    /// The category an entry for this merchant would get without a choice.
    public func automaticCategory(forMerchant name: String) async throws -> SpendingCategory? {
        try await writer.read { db in
            try CategoryResolver.decide(db, for: MerchantIdentity(name: name)).categoryID.flatMap {
                try SpendingCategory.fetchOne(db, key: $0)
            }
        }
    }
}
