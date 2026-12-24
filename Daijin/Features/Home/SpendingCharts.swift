import Charts
import DaijinCore
import SwiftUI

/// Seven days of spending, a bar each. What is confirmed is solid, what still
/// awaits stands on top in gray, and each bar opens its day.
struct WeekBars: View {
    var days: [SpendingDay]
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let height: CGFloat = 132

    var body: some View {
        HStack(alignment: .bottom, spacing: Space.half) {
            ForEach(days) { day in
                if day.isFuture {
                    column(day).accessibilityHidden(true)
                } else {
                    NavigationLink(value: LedgerRoute.evidence(.day(interval(of: day)))) { column(day) }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(label(for: day))
                        .accessibilityHint("Shows the purchases")
                        .accessibilityIdentifier("day")
                }
            }
        }
        .animation(.snappy, value: days)
    }

    private func column(_ day: SpendingDay) -> some View {
        VStack(spacing: Space.half) {
            if !typeSize.isAccessibilitySize {
                Text(day.total.confirmed.minorUnits > 0 ? day.total.confirmed.roughly : " ")
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            VStack(spacing: 2) {
                if length(day.total.awaiting) > 0 {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.secondaryInk, lineWidth: 1)
                        .frame(height: max(5, length(day.total.awaiting)))
                }
                RoundedRectangle(cornerRadius: 5)
                    .fill(day.isFuture || length(day.total.confirmed) == 0 ? Color.surfaceRaised : day.isToday ? .persimmon : .primary)
                    .frame(height: max(4, length(day.total.confirmed)))
            }
            .frame(maxWidth: 36)
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .fontWeight(day.isToday ? .semibold : .regular)
                .foregroundStyle(day.isToday ? Color.primary : Color.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    /// A refund can take a day below zero. It has no bar, and the day's list and
    /// VoiceOver label carry the exact figure.
    private func length(_ money: Money) -> CGFloat {
        let most = days.map { max(0, $0.total.confirmed.minorUnits) + max(0, $0.total.awaiting.minorUnits) }.max() ?? 0
        guard most > 0, money.minorUnits > 0 else { return 0 }
        return Self.height * CGFloat(money.minorUnits) / CGFloat(most)
    }

    private func interval(of day: SpendingDay) -> DateInterval {
        calendar.dateInterval(of: .day, for: day.date) ?? DateInterval(start: day.date, duration: 86_400)
    }

    private func label(for day: SpendingDay) -> String {
        var label = "\(day.date.formatted(.dateTime.weekday(.wide))), \(day.total.confirmed.formatted()) spent"
        if !day.total.awaiting.isZero { label += ", \(day.total.awaiting.formatted()) awaiting confirmation" }
        return label
    }
}

/// A month's spending as it added up, against an even share of the budget or,
/// without one, the month before.
struct MonthLine: View {
    var report: SpendingReport
    /// The day a finger is on, or was last.
    @Binding var selection: Int?
    @State private var touched: Int?
    /// The finger came down on the picked day, and hasn't left it.
    @State private var letsGo = false

    private struct Point: Identifiable {
        var day: Int
        var total: Int64
        var id: Int { day }
    }

    var body: some View {
        let spent = Self.running(report.days.filter { !$0.isFuture })
        let count = report.days.count
        let before = report.budget == nil ? Self.running(report.daysBefore).filter { $0.day <= count } : []
        let top = max(report.budget?.amount.minorUnits ?? 0, spent.map(\.total).max() ?? 0, before.map(\.total).max() ?? 0, 100)
        let marked = spent.first { $0.day == selection } ?? spent.last
        Chart {
            ForEach(spent) { point in
                AreaMark(x: .value("Day", point.day), y: .value("Spent", point.total))
                    .foregroundStyle(Color.surfaceRaised)
            }
            if let budget = report.budget {
                ForEach([Point(day: 0, total: 0), Point(day: count, total: budget.amount.minorUnits)]) { point in
                    LineMark(x: .value("Day", point.day), y: .value("Even share", point.total), series: .value("Line", "even"))
                }
                .foregroundStyle(Color.secondaryInk)
                .lineStyle(Self.dashes)
            }
            ForEach(before) { point in
                LineMark(x: .value("Day", point.day), y: .value("Before", point.total), series: .value("Line", "before"))
            }
            .foregroundStyle(Color.secondaryInk)
            .lineStyle(Self.dashes)
            ForEach(spent) { point in
                LineMark(x: .value("Day", point.day), y: .value("Spent", point.total), series: .value("Line", "spent"))
            }
            .foregroundStyle(Color.primary)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            if let marked {
                if selection != nil {
                    RuleMark(x: .value("Day", marked.day)).foregroundStyle(Color.secondaryInk).lineStyle(StrokeStyle(lineWidth: 1))
                }
                PointMark(x: .value("Day", marked.day), y: .value("Spent", marked.total))
                    .symbolSize(90)
                    .foregroundStyle(isToday(marked.day) ? Color.persimmon : .primary)
            }
        }
        .chartXScale(domain: 0...count)
        .chartYScale(domain: 0...(top + top / 20))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: [1, 8, 15, 22, 29]) { _ in
                AxisValueLabel().font(.subheadline).foregroundStyle(Color.secondaryInk)
            }
        }
        .chartXSelection(value: $touched)
        .frame(height: 168)
        .onChange(of: touched) { before, day in
            guard let day else {
                // Tapping the picked day again brings the whole month back.
                if letsGo { selection = nil }
                letsGo = false
                return
            }
            let picked = min(max(day, 1), max(spent.count - 1, 1))
            letsGo = picked == selection && (before == nil || letsGo)
            selection = picked
        }
        .sensoryFeedback(.selection, trigger: selection) { $1 != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spending adding up over \(report.period.title)")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            let last = max(spent.count - 1, 1), day = selection ?? last
            selection = min(max(direction == .increment ? day + 1 : day - 1, 1), last)
        }
        .accessibilityIdentifier("month-line")
    }

    private static let dashes = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5])

    /// Starts from nothing before the first day.
    private static func running(_ days: [SpendingDay]) -> [Point] {
        guard !days.isEmpty else { return [] }
        var points = [Point(day: 0, total: 0)]
        for (index, day) in days.enumerated() {
            points.append(Point(day: index + 1, total: points[index].total + day.total.confirmed.minorUnits))
        }
        return points
    }

    private func isToday(_ day: Int) -> Bool { report.days.indices.contains(day - 1) && report.days[day - 1].isToday }

    private var spoken: String {
        if let selection, let day = DayInMonth(report, day: selection) {
            return "\(day.date.formatted(.dateTime.day().month(.wide))), \(day.figure)"
        }
        var parts = ["\(report.total.confirmed.formatted()) spent"]
        if let budget = report.budget {
            parts.append("of a budget of \(budget.amount.formatted())")
        } else if let comparison = report.comparison {
            parts.append("\(comparison.previous.formatted()) in the same days before")
        }
        return parts.joined(separator: ", ")
    }
}

/// One day on the line, with what had been spent by its end.
struct DayInMonth {
    var date: Date
    var spent: SpendingTotal
    var soFar: Money

    /// "₹420, ₹8,300 so far"
    var figure: String {
        "\(spent.confirmed.formatted()), \(soFar.formatted()) so far" + (spent.awaiting.isZero ? "" : "\n\(spent.awaiting.formatted()) awaiting")
    }

    init?(_ report: SpendingReport, day: Int) {
        guard report.days.indices.contains(day - 1), !report.days[day - 1].isFuture,
              let soFar = try? Money.sum(report.days.prefix(day).map(\.total.confirmed))
        else { return nil }
        date = report.days[day - 1].date
        spent = report.days[day - 1].total
        self.soFar = soFar
    }
}

/// Money in and out, a pair of bars per period. A finger can slide across them.
struct FlowBars: View {
    var history: [PeriodFlow]
    @Binding var selection: SpendingPeriod?
    @State private var width: CGFloat = 0

    private static let height: CGFloat = 148

    var body: some View {
        HStack(alignment: .bottom, spacing: Space.small) {
            ForEach(history) { item in
                Button { selection = item.period } label: { column(item) }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(item))
                    .accessibilityAddTraits(selection == item.period ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("history-bar")
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SidewaysPan(moved: { point in
            guard width > 0, !history.isEmpty else { return }
            let index = Int(point.x / width * CGFloat(history.count))
            selection = history[min(max(index, 0), history.count - 1)].period
        }))
        .sensoryFeedback(.selection, trigger: selection) { old, _ in old != nil }
    }

    private func spoken(_ item: PeriodFlow) -> String {
        let flow = item.flow
        var parts = [item.period.title, "\(flow.arrived.formatted()) in", "\(flow.spent.confirmed.formatted()) out"]
        if !flow.arriving.isZero || !flow.spent.awaiting.isZero {
            parts.append("\(flow.arriving.formatted()) in and \(flow.spent.awaiting.formatted()) out awaiting")
        }
        return parts.joined(separator: ", ")
    }

    private func column(_ item: PeriodFlow) -> some View {
        VStack(spacing: Space.small) {
            HStack(alignment: .bottom, spacing: 3) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary, lineWidth: 1.5).frame(height: length(item.flow.arrived))
                RoundedRectangle(cornerRadius: 4).fill(Color.primary).frame(height: length(item.flow.spent.confirmed))
            }
            .frame(maxWidth: 40)
            .opacity(selection == nil || selection == item.period ? 1 : 0.35)
            Text(short(item.period))
                .font(.subheadline)
                .fontWeight(selection == item.period ? .semibold : .regular)
                .foregroundStyle(selection == item.period ? Color.primary : Color.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height + 32, alignment: .bottom)
        .contentShape(.rect)
    }

    private func short(_ period: SpendingPeriod) -> String {
        period.interval.start.formatted(period.unit == .month ? .dateTime.month(.abbreviated) : .dateTime.day().month(.defaultDigits))
    }

    private func length(_ money: Money) -> CGFloat {
        let most = history.flatMap { [$0.flow.arrived.minorUnits, $0.flow.spent.confirmed.minorUnits] }.max() ?? 0
        guard most > 0, money.minorUnits > 0 else { return 3 }
        return max(3, Self.height * CGFloat(money.minorUnits) / CGFloat(most))
    }
}

/// How much of a whole something is, as a thin line under its row.
struct ThinBar: View {
    var share: Double

    init(_ part: Money, of whole: Money) {
        share = whole.minorUnits > 0 ? min(1, max(0, Double(part.minorUnits) / Double(whole.minorUnits))) : 0
    }

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Color.surfaceRaised)
            Capsule().fill(Color.primary).frame(width: share == 0 ? 0 : max(4, space.size.width * share))
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Parts of one total side by side. The rows below name them, each with its shade.
struct PartsBar: View {
    var parts: [WaySpending]

    var body: some View {
        let shown = parts.filter { $0.total.confirmed.minorUnits > 0 }
        let whole = shown.reduce(0) { $0 + Double($1.total.confirmed.minorUnits) }
        GeometryReader { space in
            let width = space.size.width - CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(shown) { part in
                    Rectangle().fill(part.way.shade)
                        .frame(width: max(3, width * Double(part.total.confirmed.minorUnits) / whole))
                }
            }
        }
        .frame(height: 12)
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

extension PaymentWay {
    /// Light to dark, always the same for one way.
    var shade: Color {
        switch self {
        case .creditCard: .primary
        case .debitCard: .primary.opacity(0.62)
        case .upi: .primary.opacity(0.38)
        case .bankTransfer: .primary.opacity(0.22)
        case .cash: .primary.opacity(0.12)
        }
    }

    var title: String {
        switch self {
        case .creditCard: "Credit cards"
        case .debitCard: "Debit card"
        case .upi: "UPI"
        case .cash: "Cash"
        case .bankTransfer: "Bank transfer"
        }
    }
}

extension Money {
    /// Whole rupees without the sign, for a label on a chart. Never add these up.
    var roughly: String { String(Money.inr(paise: (minorUnits + 50) / 100 * 100).formatted().dropFirst()) }
}
