import DaijinCore
import SwiftUI

extension Money {
    /// "₹240", rounded to the rupee. For a sum read at a glance: beside a photo, a
    /// total, a budget. One payment always shows its paise. Never add these up.
    var wholeRupees: String { toTheRupee(down: false).formatted() }

    /// The same, rounded down: what is left never sounds like more than there is.
    var rupeesLeft: String { toTheRupee(down: true).formatted() }

    private func toTheRupee(down: Bool) -> Money {
        guard currencyCode == Money.zero.currencyCode else { return self }
        let rupees = (minorUnits.magnitude + (down ? 0 : 50)) / 100
        return .inr(paise: (minorUnits < 0 ? -1 : 1) * Int64(rupees) * 100)
    }
}

extension SpendingTotal {
    /// What isn't counted yet is said on a line of its own, and never added in.
    var figure: String {
        if awaiting.isZero { return confirmed.wholeRupees }
        return confirmed.isZero ? "\(awaiting.wholeRupees) not counted yet" : "\(confirmed.wholeRupees)\n\(awaiting.wholeRupees) not counted yet"
    }

    /// The same against a target or a limit.
    func figure(of most: Money) -> String {
        "\(confirmed.wholeRupees) of \(most.wholeRupees)" + (awaiting.isZero ? "" : "\n\(awaiting.wholeRupees) not counted yet")
    }
}

/// A rupee amount with steady digit widths. Its digits roll when it changes,
/// never when it first shows.
struct AmountText: View {
    var money: Money
    var showsPlusSign = false
    /// For a sum, which is read at a glance. VoiceOver still gets every paisa from
    /// whoever shows it.
    var isWhole = false

    var body: some View {
        Text(isWhole ? money.wholeRupees : money.formatted(showsPlusSign: showsPlusSign))
            .monospacedDigit()
            // Only says which way the digits roll. No sum is made from it.
            .rollsDigits(money, towards: Double(money.minorUnits))
    }
}

/// The large figure at the top of a screen.
struct HeroAmount: View {
    var money: Money
    var isWhole = false

    var body: some View {
        AmountText(money: money, isWhole: isWhole)
            .type(.hero)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}
