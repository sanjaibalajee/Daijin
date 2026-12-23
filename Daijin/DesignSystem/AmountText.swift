import DaijinCore
import SwiftUI

/// A rupee amount with steady digit widths.
struct AmountText: View {
    var money: Money
    var showsPlusSign = false

    var body: some View {
        Text(money.formatted(showsPlusSign: showsPlusSign))
            .monospacedDigit()
            .contentTransition(.numericText())
    }
}

/// The large figure at the top of a screen.
struct HeroAmount: View {
    var money: Money
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 52

    var body: some View {
        AmountText(money: money)
            .font(.system(size: min(size, 84), weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}
