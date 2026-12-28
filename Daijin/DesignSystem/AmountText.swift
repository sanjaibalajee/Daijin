import DaijinCore
import SwiftUI

/// A rupee amount with steady digit widths. Its digits roll when it changes,
/// never when it first shows.
struct AmountText: View {
    var money: Money
    var showsPlusSign = false

    var body: some View {
        Text(money.formatted(showsPlusSign: showsPlusSign))
            .monospacedDigit()
            // Only says which way the digits roll. No sum is made from it.
            .rollsDigits(money, towards: Double(money.minorUnits))
    }
}

/// The large figure at the top of a screen.
struct HeroAmount: View {
    var money: Money

    var body: some View {
        AmountText(money: money)
            .type(.hero)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}
