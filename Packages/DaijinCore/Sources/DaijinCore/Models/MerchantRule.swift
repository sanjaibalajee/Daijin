import Foundation

/// "Remember for this merchant": an exact rule the user confirmed.
public struct MerchantRule: Identifiable, Hashable, Codable, Sendable {
    public var merchantKey: String
    public var merchantName: String
    public var categoryID: SpendingCategory.ID
    public var createdAt: Date

    public var id: String { merchantKey }

    public init(merchantKey: String, merchantName: String, categoryID: SpendingCategory.ID, createdAt: Date) {
        self.merchantKey = merchantKey
        self.merchantName = merchantName
        self.categoryID = categoryID
        self.createdAt = createdAt
    }
}
