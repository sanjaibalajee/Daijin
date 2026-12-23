import DaijinCore
import SwiftUI

/// Spacing on an 8-point grid, with one half step.
enum Space {
    static let half: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 16
    static let large: CGFloat = 24
    static let extraLarge: CGFloat = 32
}

extension Date {
    /// "13 Dec, 11:20 AM", with the year once it isn't this one.
    var stamp: String {
        let format = Date.FormatStyle.dateTime.day().month(.abbreviated).hour().minute()
        let isThisYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
        return formatted(isThisYear ? format : format.year())
    }
}

extension SpendingCategory {
    /// The outline drawing of the category's symbol.
    var outline: String { symbol.replacing(".fill", with: "") }
}

extension Account {
    var symbol: String {
        switch kind {
        case .creditCard: "creditcard"
        case .bank: "building.columns"
        case .cash: "indianrupeesign.circle"
        }
    }

    /// "Axis Credit Card ·· 0027"
    var fullName: String {
        lastFour.map { "\(name) ·· \($0)" } ?? name
    }
}

extension LedgerEntry.PaymentMethod {
    var title: String {
        switch self {
        case .applePay: "Apple Pay"
        case .card: "Card"
        case .upi: "UPI"
        case .cash: "Cash"
        case .bankTransfer: "Bank transfer"
        }
    }

    static func options(for kind: Account.Kind) -> [LedgerEntry.PaymentMethod] {
        switch kind {
        case .creditCard: [.card, .applePay, .upi]
        case .bank: [.upi, .card, .applePay, .bankTransfer]
        case .cash: [.cash]
        }
    }
}

extension PaymentObservation.Source {
    var title: String {
        switch self {
        case .wallet: "Apple Pay"
        case .sms: "Bank SMS"
        case .email: "Bank email"
        case .statement: "Statement"
        case .manual: "Added by you"
        }
    }

    var symbol: String {
        switch self {
        case .wallet: "wave.3.right"
        case .sms: "message"
        case .email: "envelope"
        case .statement: "doc.text"
        case .manual: "hand.tap"
        }
    }
}
