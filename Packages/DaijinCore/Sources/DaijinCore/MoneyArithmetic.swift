import Foundation

public enum MoneyError: Error, Equatable, Sendable {
    case currencyMismatch
    case overflow
}

extension Money {
    public static let zero = Money.inr(paise: 0)

    public var isZero: Bool { minorUnits == 0 }
    public var isNegative: Bool { minorUnits < 0 }

    /// The absolute value, clamped rather than trapping for `Int64.min`.
    public var magnitude: Money {
        Money(
            minorUnits: minorUnits == .min ? .max : abs(minorUnits),
            currencyCode: currencyCode
        )
    }

    /// Exact addition. Throws instead of wrapping, trapping or mixing currencies.
    public func adding(_ other: Money) throws(MoneyError) -> Money {
        guard currencyCode == other.currencyCode else { throw .currencyMismatch }
        let (sum, overflow) = minorUnits.addingReportingOverflow(other.minorUnits)
        guard !overflow else { throw .overflow }
        return Money(minorUnits: sum, currencyCode: currencyCode)
    }

    public func subtracting(_ other: Money) throws(MoneyError) -> Money {
        guard currencyCode == other.currencyCode else { throw .currencyMismatch }
        let (difference, overflow) = minorUnits.subtractingReportingOverflow(other.minorUnits)
        guard !overflow else { throw .overflow }
        return Money(minorUnits: difference, currencyCode: currencyCode)
    }

    public static func sum(_ amounts: some Sequence<Money>, currencyCode: String = "INR") throws(MoneyError) -> Money {
        var total = Money(minorUnits: 0, currencyCode: currencyCode)
        for amount in amounts {
            total = try total.adding(amount)
        }
        return total
    }

    public enum FractionStyle: Sendable {
        /// `₹425`, but `₹425.50`. Paise are never rounded away.
        case automatic
        /// `₹425.00`
        case always
    }

    /// Formats with Indian lakh/crore grouping, using integer math only.
    public func formatted(fraction: FractionStyle = .automatic, showsPlusSign: Bool = false) -> String {
        let absolute = minorUnits.magnitude
        let whole = absolute / 100
        let paise = absolute % 100

        var text = Self.indianGrouping(String(whole))
        if fraction == .always || paise != 0 {
            text += paise < 10 ? ".0\(paise)" : ".\(paise)"
        }

        let sign = minorUnits < 0 ? "−" : (showsPlusSign && minorUnits > 0 ? "+" : "")
        let symbol = currencyCode == "INR" ? "₹" : "\(currencyCode) "
        return sign + symbol + text
    }

    /// Plain decimal text for exports and text fields: `-1234.50`.
    public var plainDecimal: String {
        let absolute = minorUnits.magnitude
        let paise = absolute % 100
        return "\(minorUnits < 0 ? "-" : "")\(absolute / 100).\(paise < 10 ? "0" : "")\(paise)"
    }

    private static func indianGrouping(_ digits: String) -> String {
        guard digits.count > 3 else { return digits }
        let tail = digits.suffix(3)
        var head = digits.dropLast(3)
        var groups: [Substring] = []
        while head.count > 2 {
            groups.insert(head.suffix(2), at: 0)
            head = head.dropLast(2)
        }
        if !head.isEmpty { groups.insert(head, at: 0) }
        return groups.joined(separator: ",") + "," + tail
    }
}
