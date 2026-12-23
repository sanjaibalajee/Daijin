import DaijinCore
import SwiftUI

/// A large rupee field. Keeps what was typed and shows the amount it stands for.
struct AmountField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 48

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.half) {
                Text("₹")
                    .foregroundStyle(text.isEmpty ? Color.secondaryInk : Color.primary)
                    .accessibilityHidden(true)
                TextField("0", text: $text)
                    .keyboardType(.decimalPad)
                    .focused(isFocused)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel("Amount in rupees")
                    .accessibilityIdentifier("amount")
            }
            .font(.system(size: min(size, 76), weight: .semibold))
            .monospacedDigit()

            if let reading {
                Text(reading)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryInk)
                    .accessibilityIdentifier("amount-reading")
            }
        }
    }

    /// Grouping helps from a thousand up, where a slipped digit is easy to miss.
    private var reading: String? {
        guard let money = AmountInput.typed(text) else {
            let isStarting = text.allSatisfy { "0.,".contains($0) }
            return isStarting ? nil : "Check this amount. Use at most two decimals."
        }
        return money.minorUnits >= 1_000_00 ? money.formatted() : nil
    }
}

extension AmountInput {
    /// Reads text typed on this device's number pad.
    static func typed(_ text: String) -> Money? {
        money(from: text, decimalSeparator: Locale.current.decimalSeparator ?? ".")
    }

    static func fieldText(for money: Money) -> String {
        text(for: money, decimalSeparator: Locale.current.decimalSeparator ?? ".")
    }
}
