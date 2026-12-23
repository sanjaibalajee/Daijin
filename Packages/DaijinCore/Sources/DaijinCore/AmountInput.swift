import Foundation

/// Reads rupee amounts typed by hand.
///
/// The text is never rewritten while someone types: replacing a field's
/// contents mid-keystroke can drop digits. Anything unclear is refused rather
/// than adjusted, so the amount saved is always the amount shown.
public enum AmountInput {
    /// The typed amount, or `nil` while it is empty, zero or unclear.
    ///
    /// - Parameter decimalSeparator: What this device's number pad types.
    public static func money(from text: String, decimalSeparator: String = ".") -> Money? {
        var text = westernDigits(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if decimalSeparator != ".", decimalSeparator != "," {
            text = text.replacing(decimalSeparator, with: ".")
        }
        // A lone comma from a comma keypad is a decimal point, never grouping.
        if decimalSeparator == ",", !text.contains("."), text.count(where: { $0 == "," }) == 1 {
            text = text.replacing(",", with: ".")
        }
        if text.hasSuffix("."), text.count(where: { $0 == "." }) == 1 { text.removeLast() }
        if text.hasPrefix(".") { text = "0" + text }
        guard let money = Money.parseINR(text), money.minorUnits > 0 else { return nil }
        return money
    }

    /// Number pads can type Devanagari and other digits, depending on the region.
    private static func westernDigits(_ text: String) -> String {
        String(text.map { character in
            guard
                let scalar = character.unicodeScalars.first,
                character.unicodeScalars.count == 1,
                scalar.properties.numericType == .decimal,
                let digit = character.wholeNumberValue
            else { return character }
            return Character(String(digit))
        })
    }

    /// Text for a field that starts with an amount. Reads back to the same paise.
    public static func text(for money: Money, decimalSeparator: String = ".") -> String {
        var text = money.plainDecimal
        if text.hasSuffix(".00") { text.removeLast(3) }
        return text.replacing(".", with: decimalSeparator)
    }
}
