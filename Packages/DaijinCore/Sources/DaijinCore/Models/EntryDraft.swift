import Foundation

/// What a person types when adding or editing an entry. Amounts are positive;
/// the ledger derives the sign from the kind.
public struct EntryDraft: Hashable, Sendable {
    public var kind: LedgerEntry.Kind
    public var amount: Money
    public var merchantName: String
    /// `nil` lets rules and known merchants decide.
    public var categoryID: SpendingCategory.ID?
    /// The person picked `categoryID` themselves, even if it is the one the
    /// entry already had, so no rule or renamed shop may replace it.
    public var isCategoryChosen: Bool
    /// The account the entry belongs to. For a card repayment, the card.
    public var accountID: Account.ID
    /// For a card repayment, the funding account (optional).
    /// For an own transfer, the receiving account (required).
    public var counterpartAccountID: Account.ID?
    public var paymentMethod: LedgerEntry.PaymentMethod
    public var occurredAt: Date
    public var note: String

    public init(
        kind: LedgerEntry.Kind = .purchase,
        amount: Money,
        merchantName: String = "",
        categoryID: SpendingCategory.ID? = nil,
        isCategoryChosen: Bool = false,
        accountID: Account.ID,
        counterpartAccountID: Account.ID? = nil,
        paymentMethod: LedgerEntry.PaymentMethod,
        occurredAt: Date,
        note: String = ""
    ) {
        self.kind = kind
        self.amount = amount
        self.merchantName = merchantName
        self.categoryID = categoryID
        self.isCategoryChosen = isCategoryChosen
        self.accountID = accountID
        self.counterpartAccountID = counterpartAccountID
        self.paymentMethod = paymentMethod
        self.occurredAt = occurredAt
        self.note = note
    }

    /// Shown for an entry saved without a name. It never identifies a merchant.
    public static func placeholderName(
        kind: LedgerEntry.Kind,
        paymentMethod: LedgerEntry.PaymentMethod
    ) -> String {
        switch kind {
        case .refund: "Refund"
        case .income: "Money in"
        case .fee: "Fee"
        case .cardRepayment: "Card payment"
        case .ownTransfer: "Own transfer"
        default: paymentMethod == .cash ? "Cash purchase" : "Purchase"
        }
    }

    /// ₹10 crore. A larger manual entry is almost certainly a typing slip.
    public static let largestAmount = Money.inr(paise: 10_00_00_000 * 100)
}
