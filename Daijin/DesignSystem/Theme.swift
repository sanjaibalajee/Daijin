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

    /// A day as the bank counts it, wherever the iPhone is. The year only where the
    /// day alone could be another one.
    var bankDay: String {
        let format = Date.FormatStyle(timeZone: .india).day().month(.abbreviated)
        return formatted(abs(timeIntervalSinceNow) < 330 * 86_400 ? format : format.year())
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
    /// A bank account's card is its debit card.
    func title(on kind: Account.Kind) -> String {
        switch self {
        case .applePay: "Apple Pay"
        case .card: kind == .creditCard ? "Credit card" : "Debit card"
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

extension ReviewItem.AlertGroup {
    /// The source all of it came from, as far as one can be named.
    var symbol: String {
        if StatementLayout(version: parserVersion) != nil { return "doc.text" }
        if rows.contains(where: { $0.sources == [.wallet] }) { return "wave.3.right" }
        if isFromNotifications { return "bell" }
        return parserVersion.contains(".sms.") ? "message" : "envelope"
    }
}

extension PaymentObservation.Source {
    var title: String {
        switch self {
        case .wallet: "Apple Pay"
        case .sms: "Bank SMS"
        case .email: "Bank email"
        case .notification: "Notification"
        case .statement: "Statement"
        case .manual: "Added by you"
        }
    }

    var symbol: String {
        switch self {
        case .wallet: "wave.3.right"
        case .sms: "message"
        case .email: "envelope"
        case .notification: "bell"
        case .statement: "doc.text"
        case .manual: "hand.tap"
        }
    }

    /// A payment this source reported without saying clearly how much.
    var unclearTitle: String { self == .wallet ? "Apple Pay tap" : "Unclear \(title.lowercasedFirst)" }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension ClosedRange<Date> {
    /// "1 – 31 Dec", with the year unless it is this one.
    var bankDays: String {
        var format = Date.IntervalFormatStyle(timeZone: .india).day().month(.abbreviated)
        if !Calendar.current.isDate(upperBound, equalTo: .now, toGranularity: .year) { format = format.year() }
        guard upperBound > lowerBound else { return lowerBound.bankDay }
        return (lowerBound..<upperBound).formatted(format)
    }
}

extension TimeZone {
    static let india = TimeZone(identifier: "Asia/Kolkata") ?? .current
}
