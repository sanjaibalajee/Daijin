import Foundation

/// What the user said payments to someone are.
public enum PayeeAnswer: Hashable, Sendable {
    case spending(SpendingCategory.ID)
    case ownTransfer
}

/// "Always for this payee": how every later payment to a person or a UPI ID is
/// settled without asking.
public struct PayeeRule: Identifiable, Hashable, Codable, Sendable {
    /// The UPI ID where the bank prints one, otherwise the name.
    public var payeeKey: String
    public var payeeName: String
    /// What spending is filed under. `nil` for money that stays the user's own.
    public var categoryID: SpendingCategory.ID?
    public var createdAt: Date

    public var id: String { payeeKey }
    public var answer: PayeeAnswer { categoryID.map(PayeeAnswer.spending) ?? .ownTransfer }

    public init(payeeKey: String, payeeName: String, answer: PayeeAnswer, createdAt: Date) {
        self.payeeKey = payeeKey
        self.payeeName = payeeName
        if case .spending(let category) = answer { categoryID = category }
        self.createdAt = createdAt
    }
}

/// Whom a payment went to, for offering "Always for ..." beside its question.
public struct Payee: Hashable, Sendable {
    public var key: String
    public var name: String
    /// Other payments to them, answered or not.
    public var otherPayments: Int
    /// The other payments still waiting for an answer. "Always" settles them too.
    public var waiting: [EntryRow]
    public var rule: PayeeRule?
}
