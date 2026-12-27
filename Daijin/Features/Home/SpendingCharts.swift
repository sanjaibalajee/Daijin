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
            // By its place in the week, so that in another week each bar grows or
            // shrinks where it stands.
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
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
        .joinsMotion(Motion.quick, value: days)
    }

    private func column(_ day: SpendingDay) -> some View {
        VStack(spacing: Space.half) {
            if !typeSize.isAccessibilitySize {
                Text(day.total.confirmed.minorUnits > 0 ? day.total.confirmed.roughly : " ")
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryInk)
                    .shrinksToFit(.sub)
            }
            VStack(spacing: 2) {
                if length(day.total.awaiting) > 0 {
                    RoundedRectangle(cornerRadius: Radius.bar)
                        .strokeBorder(Color.secondaryInk, lineWidth: 1)
                        .frame(height: max(5, length(day.total.awaiting)))
                }
                RoundedRectangle(cornerRadius: Radius.bar)
                    .fill(day.isFuture || length(day.total.confirmed) == 0 ? AnyShapeStyle(Color.surfaceRaised) : AnyShapeStyle((day.isToday ? Tint.persimmon : .leaf).color.gradient))
                    .frame(height: max(4, length(day.total.confirmed)))
            }
            .frame(maxWidth: 36)
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .fontWeight(day.isToday ? .semibold : .regular)
                .foregroundStyle(day.isToday ? Color.primary : Color.secondaryInk)
                .shrinksToFit(.sub)
        }
        .font(TextRole.sub.font)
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
        if !day.total.awaiting.isZero { label += ", \(day.total.awaiting.formatted()) not counted yet" }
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
                    .foregroundStyle(LinearGradient(colors: [Tint.leaf.color.opacity(0.34), Tint.leaf.color.opacity(0.04)], startPoint: .top, endPoint: .bottom))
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
            .foregroundStyle(Tint.leaf.color)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            if let marked {
                if selection != nil {
                    RuleMark(x: .value("Day", marked.day)).foregroundStyle(Color.secondaryInk).lineStyle(StrokeStyle(lineWidth: 1))
                }
                PointMark(x: .value("Day", marked.day), y: .value("Spent", marked.total))
                    .symbolSize(90)
                    .foregroundStyle(isToday(marked.day) ? Color.persimmon : Tint.leaf.color)
            }
        }
        .chartXScale(domain: 0...count)
        .chartYScale(domain: 0...(top + top / 20))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: [1, 8, 15, 22, 29]) { _ in
                AxisValueLabel().font(TextRole.sub.font).foregroundStyle(Color.secondaryInk)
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
        .sensoryFeedback(Haptic.selection, trigger: selection) { $1 != nil }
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
        "\(spent.confirmed.formatted()), \(soFar.formatted()) so far" + (spent.awaiting.isZero ? "" : "\n\(spent.awaiting.formatted()) not counted yet")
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
        .sensoryFeedback(Haptic.selection, trigger: selection) { old, _ in old != nil }
    }

    private func spoken(_ item: PeriodFlow) -> String {
        let flow = item.flow
        var parts = [item.period.title, "\(flow.arrived.formatted()) in", "\(flow.spent.confirmed.formatted()) out"]
        if !flow.arriving.isZero || !flow.spent.awaiting.isZero {
            parts.append("\(flow.arriving.formatted()) in and \(flow.spent.awaiting.formatted()) out not counted yet")
        }
        return parts.joined(separator: ", ")
    }

    private func column(_ item: PeriodFlow) -> some View {
        VStack(spacing: Space.small) {
            HStack(alignment: .bottom, spacing: 3) {
                RoundedRectangle(cornerRadius: Radius.bar).strokeBorder(Tint.leaf.color, lineWidth: 1.5).frame(height: length(item.flow.arrived))
                RoundedRectangle(cornerRadius: Radius.bar).fill(Tint.sea.color.gradient).frame(height: length(item.flow.spent.confirmed))
            }
            .frame(maxWidth: 40)
            .opacity(selection == nil || selection == item.period ? 1 : 0.35)
            Text(short(item.period))
                .font(TextRole.sub.font)
                .fontWeight(selection == item.period ? .semibold : .regular)
                .foregroundStyle(selection == item.period ? Color.primary : Color.secondaryInk)
                .shrinksToFit(.sub)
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
    var tint: Tint?

    init(_ part: Money, of whole: Money, tint: Tint? = nil) {
        self.tint = tint
        share = whole.minorUnits > 0 ? min(1, max(0, Double(part.minorUnits) / Double(whole.minorUnits))) : 0
    }

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Color.surfaceRaised)
            Capsule().fill(tint?.color ?? .primary).frame(width: share == 0 ? 0 : max(Radius.bar, space.size.width * share))
        }
        .frame(height: Radius.bar)
        .accessibilityHidden(true)
    }
}

/// The ways of paying side by side. The rows below name them, each with its mark.
struct PartsBar: View {
    var parts: [WaySpending]

    var body: some View { SharesBar(parts: parts, amount: \.total.confirmed) { WayMark(way: $0.way) } }
}

/// The categories side by side, each in its color. The rows below name them.
struct CategoriesBar: View {
    var parts: [CategorySpending]

    var body: some View {
        SharesBar(parts: parts, amount: \.total.confirmed) { part in
            let shape = RoundedRectangle(cornerRadius: Radius.bar)
            shape.fill(SpendingCategory.tint(of: part.category?.id).color.gradient).sheen(in: shape, strength: 0.5)
        }
        .joinsMotion(Motion.move, value: parts)
    }
}

/// Parts of one total side by side, with a hairline of the page between them.
private struct SharesBar<Part: Identifiable, Mark: View>: View {
    var parts: [Part]
    var amount: KeyPath<Part, Money>
    @ViewBuilder var mark: (Part) -> Mark

    private static var gap: CGFloat { 2 }

    var body: some View {
        let shown = parts.filter { $0[keyPath: amount].minorUnits > 0 }
        let whole = shown.reduce(0) { $0 + Double($1[keyPath: amount].minorUnits) }
        GeometryReader { space in
            let width = space.size.width - CGFloat(max(0, shown.count - 1)) * Self.gap
            HStack(spacing: Self.gap) {
                ForEach(shown) { part in
                    mark(part).frame(width: max(Radius.bar, width * Double(part[keyPath: amount].minorUnits) / whole))
                }
            }
        }
        .frame(height: Space.medium)
        .accessibilityHidden(true)
    }
}

/// How one way of paying is drawn in the bar and beside its name: three fills,
/// then two outlines, so that color is never the only thing that tells them apart.
struct WayMark: View {
    var way: PaymentWay

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.bar)
        switch way {
        case .creditCard: shape.fill(Tint.iris.color.gradient)
        case .debitCard: shape.fill(Tint.sea.color.gradient)
        case .upi: shape.fill(Tint.leaf.color.gradient)
        case .bankTransfer: shape.strokeBorder(Tint.honey.color, lineWidth: 1.5)
        case .cash: shape.strokeBorder(Tint.stone.color, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
        }
    }
}

extension PaymentWay {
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
    /// Whole rupees without the sign, for a label on a chart: "9,999", then
    /// "12.3K" and "1.2L", so it fits above a bar at 13 pt. Never add these up.
    var roughly: String {
        let rupees = (minorUnits + 50) / 100
        switch rupees {
        case ..<10_000: return String(Money.inr(paise: rupees * 100).formatted().dropFirst())
        case ..<99_950: return Self.short(rupees, per: 1_000) + "K"
        default: return Self.short(rupees, per: 100_000) + "L"
        }
    }

    /// One decimal, in whole-number steps: "12.3", and "12" rather than "12.0".
    private static func short(_ rupees: Int64, per unit: Int64) -> String {
        let tenths = (rupees * 10 + unit / 2) / unit
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }
}
