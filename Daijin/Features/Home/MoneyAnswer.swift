import DaijinCore
import SwiftUI

/// The one number at the top of Money, and what it says. With a budget it is
/// what is left for each day, otherwise what was spent.
struct MoneyAnswer: Equatable {
    var figure: Money
    /// Reads on from the figure: "a day until 31 Dec".
    var words: String
    /// More went out than was planned.
    var isOver = false
    /// The figure is what was spent, and opens the payments behind it.
    var isSpent = false

    init(_ report: SpendingReport, now: Date, calendar: Calendar) {
        let period = report.period, isCurrent = period.contains(now)
        guard isCurrent, let budget = report.budget ?? report.weekBudget else {
            figure = report.total.confirmed
            isSpent = true
            words = switch period.unit {
            case .month: "spent in \(period.title)"
            case .week: isCurrent ? "spent this week" : "spent, \(period.title)"
            }
            return
        }
        let left = budget.remaining, safe = budget.remainingAfterAwaiting
        guard !left.isNegative else {
            figure = left.magnitude
            words = period.unit == .month ? "over your budget" : "over this week’s share"
            isOver = true
            return
        }
        let end = "until \((period.interval.end - 1).formatted(.dateTime.day().month(.abbreviated)))"
        // Whole rupees, and never more than there is.
        if let day = budget.perDay.map({ Money.inr(paise: $0.minorUnits / 100 * 100) }), day.minorUnits > 0, budget.daysLeft > 1 {
            figure = day
            words = "a day \(end)"
        } else {
            figure = safe.minorUnits > 0 ? safe : left
            words = budget.daysLeft == 1 ? "left for today" : "left \(end)"
        }
    }
}

/// The answer, the bar it is read from, and what is behind it. The cat looks over
/// the bar, and a sideways swipe steps through time.
struct MoneyAnswerView: View {
    var report: SpendingReport
    var editBudget: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    private var period: SpendingPeriod { report.period }
    private var budget: BudgetStatus? { report.budget ?? report.weekBudget }
    private var isCurrent: Bool { period.contains(model.now) }

    var body: some View {
        let answer = MoneyAnswer(report, now: model.now, calendar: model.calendar)
        VStack(alignment: .leading, spacing: 0) {
            // The cat stands beside the words, so it can never cover the number. The
            // largest text sizes need the whole width.
            HStack(alignment: .bottom) {
                if answer.isSpent { spentLink { headline(answer) } } else {
                    headline(answer)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(answer.figure.formatted()) \(answer.words)")
                        .accessibilityIdentifier("budget-day")
                }
                if !typeSize.isAccessibilitySize {
                    CatView(pose: .peek)
                        .frame(width: Self.catWidth)
                        .padding(.bottom, -Self.catWidth * CatView.pawShare)
                }
            }
            .zIndex(1)
            if let budget {
                BudgetBar(budget: budget)
                if !answer.isSpent { spentOfBudget(budget) }
            }
            VStack(alignment: .leading, spacing: 0) {
                if let budget, isCurrent {
                    left(budget)
                } else {
                    budgetLine
                    if !report.total.awaiting.isZero { awaiting("\(report.total.awaiting.wholeRupees) not counted yet") }
                }
                if let budget, isCurrent, let over = budget.overPace { pace(over) }
                GapNotes(gaps: report.gaps, period: period.interval)
            }
        }
        .stepsThroughTime(from: period)
    }

    private static let catWidth: CGFloat = 64

    private func headline(_ answer: MoneyAnswer) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HeroAmount(money: answer.figure, isWhole: true).foregroundStyle(answer.isOver ? Color.persimmon : .primary)
            Text(answer.words).multilineTextAlignment(.leading).contentTransition(.opacity)
        }
        .padding(.bottom, Space.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private func spentLink(@ViewBuilder _ label: () -> some View) -> some View {
        NavigationLink(value: LedgerRoute.evidence(.spent(period.title, LedgerFilter(interval: period.interval))), label: label)
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Spent, \(period.title), \(report.total.confirmed.formatted())")
            .accessibilityHint("Shows the purchases")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("period-total")
    }

    /// "₹25,889 spent" on one end of the bar and "of ₹45,000" on the other.
    private func spentOfBudget(_ budget: BudgetStatus) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.medium))
        return layout {
            spentLink {
                Text("\(report.total.confirmed.wholeRupees) spent")
                    .monospacedDigit()
                    .rollsDigits(report.total.confirmed)
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                    .contentShape(.rect)
            }
            budgetButton("of \(budget.amount.wholeRupees)")
        }
    }

    /// What a past month was meant to be, or the way to a first budget.
    @ViewBuilder
    private var budgetLine: some View {
        if let budget {
            let left = budget.remaining
            line("of \(budget.amount.wholeRupees), \(left.isZero ? "to the rupee" : "\(left.magnitude.wholeRupees) \(left.isNegative ? "over" : "under")")")
                .accessibilityIdentifier("budget")
        } else if isCurrent {
            Button("Set a budget", systemImage: "target", action: editBudget)
                .buttonStyle(.quietCapsule(.leaf))
                .padding(.vertical, Space.small)
                .accessibilityHint("Then this page says what is left for each day")
                .accessibilityIdentifier("budget")
        }
    }

    private func budgetButton(_ text: String) -> some View {
        Button(action: editBudget) { line(text) }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Changes the monthly budget")
            .accessibilityIdentifier("budget")
    }

    /// Never sounds like more than there is: what isn't counted yet is taken off, in words.
    @ViewBuilder
    private func left(_ budget: BudgetStatus) -> some View {
        let waiting = budget.spent.awaiting, safe = budget.remainingAfterAwaiting
        if budget.remaining.isNegative {
            if !waiting.isZero { awaiting("\(waiting.wholeRupees) not counted yet") }
        } else if waiting.isZero {
            line("\(budget.remaining.rupeesLeft) left")
        } else if safe.isNegative {
            awaiting("\(budget.remaining.rupeesLeft) left, but \(waiting.wholeRupees) isn’t counted yet")
        } else {
            // The paler end of the bar is the same sum.
            awaiting("\(safe.rupeesLeft) left if \(waiting.wholeRupees) counts")
        }
    }

    private func awaiting(_ text: String) -> some View {
        NavigationLink(value: LedgerRoute.evidence(.awaiting(LedgerFilter(interval: period.interval)))) { line(text, symbol: "clock") }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(text). \(report.total.awaiting.formatted()) not in the total yet")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("awaiting")
    }

    private func pace(_ over: Money) -> some View {
        let isAhead = !over.isNegative && !over.isZero
        // The notch on the bar is today's plan.
        let text = over.isZero ? "Right on plan" : "\(over.magnitude.wholeRupees) \(isAhead ? "over" : "under") today’s plan"
        return HStack(spacing: Space.half) {
            Image(systemName: isAhead ? "arrow.up.right" : "checkmark").imageScale(.small).accessibilityHidden(true)
            Text(text).monospacedDigit().rollsDigits(text)
        }
        .foregroundStyle((isAhead ? Tint.persimmon : .leaf).color)
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pace")
    }

    private func line(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: Space.half) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).monospacedDigit().rollsDigits(text).multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.secondaryInk)
        .frame(minHeight: Row.target)
        .contentShape(.rect)
    }
}

/// How much of the budget is gone: green while there is enough for the days left,
/// persimmon once more went than planned. The words under it say the same. What
/// isn't counted yet stands behind it, paler, and a notch marks today's plan.
struct BudgetBar: View {
    var budget: BudgetStatus

    private static let height: CGFloat = 14

    var body: some View {
        let isAhead = budget.remaining.isNegative || (budget.overPace.map { !$0.isNegative && !$0.isZero } ?? false)
        let tint = isAhead ? Tint.persimmon : .leaf
        GeometryReader { space in
            let spent = width(of: budget.spent.confirmed, in: space.size.width)
            let waiting = width(of: (try? budget.spent.confirmed.adding(budget.spent.awaiting)) ?? budget.spent.confirmed, in: space.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.surfaceRaised)
                if waiting > spent { Capsule().fill(tint.color.opacity(0.38)).frame(width: waiting) }
                if spent > 0 {
                    Capsule().fill(tint.color.gradient).sheen(in: Capsule(), strength: 0.7).frame(width: spent)
                }
                if let pace = budget.pace, !budget.remaining.isNegative {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 2, height: Self.height + 6)
                        .offset(x: min(width(of: pace, in: space.size.width), space.size.width - 2))
                }
            }
            .frame(height: Self.height)
            .motion(Motion.move, value: budget)
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    /// Something spent always shows, however little.
    private func width(of money: Money, in whole: CGFloat) -> CGFloat {
        guard budget.amount.minorUnits > 0, money.minorUnits > 0 else { return 0 }
        return max(Self.height, whole * min(1, CGFloat(money.minorUnits) / CGFloat(budget.amount.minorUnits)))
    }
}
