import DaijinCore
import SwiftUI

/// Seven days of confirmed spending, a dot each. The area of a dot follows the
/// amount, a ring means something is still awaiting, and each dot opens its day.
struct WeekDots: View {
    var days: [TodaySummary.Day]
    @ScaledMetric(relativeTo: .body) private var largest: CGFloat = 36
    @Environment(\.calendar) private var calendar

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                if day.isFuture {
                    column(day).accessibilityHidden(true)
                } else {
                    NavigationLink(value: LedgerRoute.day(interval(of: day))) { column(day) }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(label(for: day))
                        .accessibilityHint("Shows the purchases")
                }
            }
        }
        .animation(.snappy, value: days)
    }

    private func column(_ day: TodaySummary.Day) -> some View {
        VStack(spacing: Space.small) {
            Circle()
                .fill(color(of: day))
                .frame(width: diameter(of: day), height: diameter(of: day))
                .padding(3)
                .overlay {
                    if !day.total.awaiting.isZero { Circle().strokeBorder(Color.secondaryInk, lineWidth: 1) }
                }
                .frame(height: limit + 6)
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .font(.subheadline)
                .foregroundStyle(day.isToday ? Color.primary : Color.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func color(of day: TodaySummary.Day) -> Color {
        if day.isToday { return .persimmon }
        return day.isFuture ? .surfaceRaised : .primary
    }

    private var limit: CGFloat { min(largest, 40) }

    /// A refund can take a day below zero. It keeps the smallest dot, and the
    /// day's list and VoiceOver label carry the exact figure.
    private func diameter(of day: TodaySummary.Day) -> CGFloat {
        let most = days.map(\.total.confirmed.minorUnits).max() ?? 0
        guard most > 0, day.total.confirmed.minorUnits > 0 else { return 6 }
        return max(6, (Double(day.total.confirmed.minorUnits) / Double(most)).squareRoot() * limit)
    }

    private func interval(of day: TodaySummary.Day) -> DateInterval {
        calendar.dateInterval(of: .day, for: day.date) ?? DateInterval(start: day.date, duration: 86_400)
    }

    private func label(for day: TodaySummary.Day) -> String {
        var label = "\(day.date.formatted(.dateTime.weekday(.wide))), \(day.total.confirmed.formatted()) spent"
        if !day.total.awaiting.isZero { label += ", \(day.total.awaiting.formatted()) awaiting confirmation" }
        return label
    }
}
