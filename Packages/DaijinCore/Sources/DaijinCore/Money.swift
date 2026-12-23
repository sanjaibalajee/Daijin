import Foundation

/// Represents a monetary amount in signed integer minor units (for INR, paise).
/// Floating-point types are intentionally avoided across the ledger to keep
/// totals, splits, and statement reconciliation exact.
public struct Money: Sendable, Hashable, Codable {
    public let minorUnits: Int64
    public let currencyCode: String

    public init(minorUnits: Int64, currencyCode: String = "INR") {
        self.minorUnits = minorUnits
        self.currencyCode = currencyCode.uppercased()
    }

    public static func inr(paise: Int64) -> Money {
        Money(minorUnits: paise, currencyCode: "INR")
    }

    /// Parses Indian and international grouped currency strings such as
    /// `"₹1,23,456.78"`, `"INR 425.50"`, `"Rs. 1,425"`, or `"-₹200.00"`
    /// into exact signed minor units without passing through binary floating point.
    public static func parseINR(_ raw: String) -> Money? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var isNegative = false
        if text.hasPrefix("-") {
            isNegative = true
            text.removeFirst()
        } else if text.hasPrefix("+") {
            text.removeFirst()
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let prefixes = ["₹", "INR", "inr", "Rs.", "rs.", "RS.", "Rs", "rs", "RS"]
        for prefix in prefixes where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("-") {
            guard !isNegative else { return nil }
            isNegative = true
            text.removeFirst()
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let groupedWhole = parts.first, parts.count <= 2, hasValidGrouping(groupedWhole) else {
            return nil
        }

        let wholePart = groupedWhole.replacing(",", with: "")
        guard !wholePart.isEmpty, wholePart.allSatisfy(\.isASCII), wholePart.allSatisfy(\.isNumber) else {
            return nil
        }

        let fractionDigits: String
        if parts.count == 2 {
            let frac = String(parts[1])
            guard !frac.isEmpty, frac.count <= 2, frac.allSatisfy(\.isASCII), frac.allSatisfy(\.isNumber) else {
                return nil
            }
            fractionDigits = frac.count == 1 ? frac + "0" : frac
        } else {
            fractionDigits = "00"
        }

        guard let whole = Int64(wholePart),
              let paise = Int64(fractionDigits) else {
            return nil
        }

        let (scaled, overflow1) = whole.multipliedReportingOverflow(by: 100)
        guard !overflow1 else { return nil }
        let (total, overflow2) = scaled.addingReportingOverflow(paise)
        guard !overflow2 else { return nil }

        return Money.inr(paise: isNegative ? -total : total)
    }

    /// Accepts no separators, Indian grouping (`1,23,456`) or international
    /// grouping (`123,456`). A misplaced comma is ambiguous, so it is rejected
    /// instead of silently changing the amount by a factor of ten.
    private static func hasValidGrouping(_ whole: Substring) -> Bool {
        let groups = whole.split(separator: ",", omittingEmptySubsequences: false)
        guard groups.count > 1 else { return true }
        guard let last = groups.last, last.count == 3, let first = groups.first, !first.isEmpty else {
            return false
        }
        let middle = groups.dropFirst().dropLast()
        let isIndian = first.count <= 2 && middle.allSatisfy { $0.count == 2 }
        let isInternational = first.count <= 3 && middle.allSatisfy { $0.count == 3 }
        return isIndian || isInternational
    }
}
