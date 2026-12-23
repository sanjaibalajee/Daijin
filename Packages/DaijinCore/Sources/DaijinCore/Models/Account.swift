import Foundation

/// A user-confirmed place money moves from or to.
public struct Account: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<Account>

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case creditCard
        case bank
        case cash
    }

    public enum Issuer: String, Codable, Sendable, CaseIterable {
        case axis
        case hsbc
        case other

        public var displayName: String {
            switch self {
            case .axis: "Axis Bank"
            case .hsbc: "HSBC"
            case .other: "Another bank"
            }
        }
    }

    public let id: ID
    public var name: String
    public var kind: Kind
    public var issuer: Issuer?
    /// The last four digits as printed by the issuer. Never derived by joining
    /// separate masked digit groups, and never used alone to route a payment.
    public var lastFour: String?
    /// Balance before the first recorded entry. Money owed on a card is negative.
    public var openingBalanceMinor: Int64
    public var isArchived: Bool
    public var createdAt: Date

    public init(
        id: ID = .make(),
        name: String,
        kind: Kind,
        issuer: Issuer? = nil,
        lastFour: String? = nil,
        openingBalance: Money = .zero,
        isArchived: Bool = false,
        createdAt: Date
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.issuer = issuer
        self.lastFour = lastFour
        self.openingBalanceMinor = openingBalance.minorUnits
        self.isArchived = isArchived
        self.createdAt = createdAt
    }

    public static let defaultCashID = ID("account.cash")

    public static func defaultCash(createdAt: Date) -> Account {
        Account(id: defaultCashID, name: "Cash", kind: .cash, createdAt: createdAt)
    }

    /// `true` for exactly four ASCII digits.
    public static func isValidLastFour(_ text: String) -> Bool {
        text.count == 4 && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
