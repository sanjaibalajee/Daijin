import DaijinCore
import SwiftUI

/// A large rupee field. `text` is what was typed; the field shows it with commas,
/// so that a slipped digit is easy to see.
struct AmountField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    @State private var shown = ""
    /// The last key went to the end, where putting commas in can't move the cursor.
    @State private var isAtEnd = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.half) {
                Text("₹")
                    .foregroundStyle(text.isEmpty ? Color.secondaryInk : Color.primary)
                    .accessibilityHidden(true)
                TextField("0", text: $shown)
                    .keyboardType(.decimalPad)
                    .focused(isFocused)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel("Amount in rupees")
                    .accessibilityIdentifier("amount")
            }
            .type(.hero)
            .monospacedDigit()

            if isUnclear {
                Text("Check this amount. Use at most two decimals.")
                    .type(.sub)
                    .accessibilityIdentifier("amount-reading")
            }
        }
        .onChange(of: text, initial: true) { _, text in
            if text != AmountInput.ungrouped(shown) { shown = AmountInput.grouped(text) }
        }
        .onChange(of: shown) { old, new in typed(old, new) }
        // Between two keys, never during one: changing a field under a finger can
        // drop a digit.
        .task(id: Pause(shown: shown, isFocused: isFocused.wrappedValue)) {
            let grouped = AmountInput.grouped(text)
            guard grouped != shown else { return }
            if isFocused.wrappedValue {
                guard isAtEnd else { return }
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            shown = grouped
        }
    }

    private struct Pause: Equatable {
        var shown: String
        var isFocused: Bool
    }

    private func typed(_ old: String, _ new: String) {
        guard new != AmountInput.grouped(text) else { return }
        isAtEnd = new.hasPrefix(old) || old.hasPrefix(new)
        // Commas that weren't there before were pasted, and are read as they are.
        let isPasted = new.count(where: { $0 == "," }) > old.count(where: { $0 == "," })
        text = isPasted ? new : AmountInput.ungrouped(new)
    }

    private var isUnclear: Bool {
        AmountInput.typed(text) == nil && !text.allSatisfy { "0.,".contains($0) }
    }
}

extension AmountInput {
    /// Reads text typed on this device's number pad.
    static func typed(_ text: String) -> Money? {
        money(from: text, decimalSeparator: separator)
    }

    static func fieldText(for money: Money) -> String {
        text(for: money, decimalSeparator: separator)
    }

    private static var separator: String { Locale.current.decimalSeparator ?? "." }

    /// "123456.5" as "1,23,456.5". Text that isn't a clear amount stays as it is, and
    /// so does everything where a comma is what starts the paise.
    static func grouped(_ text: String) -> String {
        guard separator == ".", typed(text) != nil else { return text }
        let parts = ungrouped(text).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first, whole.count > 3 else { return ungrouped(text) }
        var groups = [whole.suffix(3)], rest = whole.dropLast(3)
        while !rest.isEmpty {
            groups.insert(rest.suffix(2), at: 0)
            rest = rest.dropLast(2)
        }
        return ([groups.joined(separator: ",")] + parts.dropFirst().map(String.init)).joined(separator: ".")
    }

    static func ungrouped(_ text: String) -> String { separator == "." ? text.replacing(",", with: "") : text }
}
