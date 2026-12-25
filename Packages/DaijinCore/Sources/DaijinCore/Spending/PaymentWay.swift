import Foundation
import GRDB

/// How a payment was made, told apart by the account it left and the method.
/// Every payment has exactly one, so the ways of a period add up to its total.
public enum PaymentWay: String, CaseIterable, Codable, Hashable, Sendable {
    /// Anything a credit card paid, also by Apple Pay or as UPI on that card.
    case creditCard
    /// A bank account's card, also through Apple Pay.
    case debitCard
    case upi
    case cash
    case bankTransfer

    public init(account: Account.Kind, method: LedgerEntry.PaymentMethod) {
        self = switch (account, method) {
        case (.creditCard, _): .creditCard
        case (.cash, _): .cash
        case (.bank, .card), (.bank, .applePay): .debitCard
        case (.bank, .upi): .upi
        case (.bank, .cash): .cash
        case (.bank, .bankTransfer): .bankTransfer
        }
    }

    /// The same rule for a `ledgerEntry` aliased as `e`.
    static let sql: SQL = """
        (SELECT CASE
            WHEN w.kind = 'creditCard' THEN 'creditCard'
            WHEN w.kind = 'cash' OR e.paymentMethod = 'cash' THEN 'cash'
            WHEN e.paymentMethod IN ('card', 'applePay') THEN 'debitCard'
            WHEN e.paymentMethod = 'upi' THEN 'upi'
            ELSE 'bankTransfer' END
        FROM account w WHERE w.id = e.accountID)
        """
}

extension PaymentWay: DatabaseValueConvertible {}

public struct WaySpending: Identifiable, Hashable, Sendable {
    public var way: PaymentWay
    public var total: SpendingTotal
    public var id: PaymentWay { way }
}

public struct AccountSpending: Identifiable, Hashable, Sendable {
    public var account: Account
    public var total: SpendingTotal
    public var id: Account.ID { account.id }
}
