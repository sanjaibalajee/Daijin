import Foundation

/// One financial movement, backed by one or more observations.
///
/// `amountMinor` is signed from the account's point of view: money leaving is
/// negative and money arriving is positive.
public struct LedgerEntry: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<LedgerEntry>

    /// What the movement means. Independent of how certain it is.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case purchase
        case fee
        case refund
        /// Paying a credit-card bill. A movement, never spending.
        case cardRepayment
        /// Money moved between the user's own accounts, including ATM cash.
        case ownTransfer
        /// Money received that is not a refund.
        case income
        /// Money left the account, but whether it is spending or a transfer
        /// needs the user. Typically a UPI payment to a person.
        case unresolved

        /// Kinds that may carry a spending category.
        public var isCategorizable: Bool {
            switch self {
            case .purchase, .fee, .refund: true
            case .cardRepayment, .ownTransfer, .income, .unresolved: false
            }
        }

        public var isMovement: Bool { self == .cardRepayment || self == .ownTransfer }
    }

    /// How certain the movement is. Independent of what it means.
    public enum Lifecycle: String, Codable, Sendable, CaseIterable {
        /// Expected later, such as an upcoming auto-debit. Adds zero.
        case scheduled
        /// Declined or reversed before settling. Adds zero.
        case failed
        /// Seen by one immediate source and awaiting the issuer.
        case provisional
        /// Confirmed by the issuer or entered by the user.
        case confirmed
        /// Verified against posted account activity.
        case posted

        /// Evidence can only move an entry forward along this scale, so the
        /// result is the same whichever order it arrives in. A decline settles
        /// a tap; a confirmed debit outranks a decline.
        var certainty: Int {
            switch self {
            case .scheduled: 0
            case .provisional: 1
            case .failed: 2
            case .confirmed: 3
            case .posted: 4
            }
        }
    }

    public enum CategorySource: String, Codable, Sendable {
        /// Chosen by the user for this entry. Always wins.
        case explicit
        /// Applied by a rule the user confirmed.
        case rule
        /// A merchant Daijin recognizes.
        case alias
    }

    public enum PaymentMethod: String, Codable, Sendable, CaseIterable {
        case applePay
        case card
        case upi
        case cash
        case bankTransfer
    }

    public let id: ID
    public var accountID: Account.ID
    public var kind: Kind
    public var lifecycle: Lifecycle
    public var amountMinor: Int64
    public var currencyCode: String
    /// The charge in the merchant's currency, kept apart from the settled amount.
    public var originalAmountMinor: Int64?
    public var originalCurrencyCode: String?
    public var merchantName: String
    public var merchantKey: String
    public var categoryID: SpendingCategory.ID?
    public var categorySource: CategorySource?
    public var paymentMethod: PaymentMethod
    public var note: String
    public var occurredAt: Date
    public var postedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    /// Seeded by the demo. Entries the user adds while exploring are not samples.
    public var isSample: Bool

    public var amount: Money { Money(minorUnits: amountMinor, currencyCode: currencyCode) }

    public init(
        id: ID = .make(),
        accountID: Account.ID,
        kind: Kind,
        lifecycle: Lifecycle,
        amount: Money,
        originalAmount: Money? = nil,
        merchantName: String,
        merchantKey: String,
        categoryID: SpendingCategory.ID? = nil,
        categorySource: CategorySource? = nil,
        paymentMethod: PaymentMethod,
        note: String = "",
        occurredAt: Date,
        postedAt: Date? = nil,
        createdAt: Date,
        isSample: Bool = false
    ) {
        self.id = id
        self.accountID = accountID
        self.kind = kind
        self.lifecycle = lifecycle
        self.amountMinor = amount.minorUnits
        self.currencyCode = amount.currencyCode
        self.originalAmountMinor = originalAmount?.minorUnits
        self.originalCurrencyCode = originalAmount?.currencyCode
        self.merchantName = merchantName
        self.merchantKey = merchantKey
        self.categoryID = categoryID
        self.categorySource = categorySource
        self.paymentMethod = paymentMethod
        self.note = note
        self.occurredAt = occurredAt
        self.postedAt = postedAt
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.isSample = isSample
    }
}
