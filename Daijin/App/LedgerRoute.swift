import DaijinCore
import Foundation

/// Pages `Money` can push.
enum LedgerRoute: Hashable {
    /// What needs a look, from the first row of Money.
    case review
    /// Every payment, with search and filters, from "Latest".
    case activity
    case entry(LedgerEntry.ID)
    case categories(SpendingPeriod)
    case merchants(SpendingPeriod)
    /// Money in and out over the periods up to this one.
    case history(SpendingPeriod)
    /// What else there is to say about a period, behind Money's first page.
    case more(SpendingPeriod)
    case card(Account.ID)
    /// The entries a number is made of.
    case evidence(Evidence)
}

/// What to list for a number or a claim. The list and its total are read from
/// the same filter, so they always agree.
struct Evidence: Hashable {
    enum Part: Hashable {
        case confirmed(LedgerFilter)
        case awaiting(LedgerFilter)
        /// Confirmed, or still waiting to be.
        case moneyIn(DateInterval, isArriving: Bool)
        case billPayments(DateInterval)
        case unpriced(DateInterval)
        case inReview(DateInterval)
    }

    struct Group: Hashable, Identifiable {
        var title: String
        var part: Part
        var id: Self { self }
    }

    var title: String
    var groups: [Group]

    /// What a filter counts, and what is still awaiting.
    static func spent(_ title: String, _ filter: LedgerFilter, heading: String = "Spent") -> Evidence {
        Evidence(title: title, groups: [
            Group(title: heading, part: .confirmed(filter)),
            Group(title: "Not counted yet", part: .awaiting(filter)),
        ])
    }

    /// One part of a period, under its own name. The heading says which days.
    static func part(_ name: String, of interval: DateInterval, _ filter: LedgerFilter) -> Evidence {
        spent(name, filter, heading: interval.days)
    }

    static func day(_ day: DateInterval) -> Evidence {
        spent(day.start.formatted(.dateTime.weekday(.wide).day().month(.wide)), LedgerFilter(interval: day))
    }

    static func awaiting(_ filter: LedgerFilter, title: String = "Not counted yet") -> Evidence {
        Evidence(title: title, groups: [Group(title: filter.interval?.days ?? "Not counted yet", part: .awaiting(filter))])
    }

    static func change(_ change: SpendingChange) -> Evidence {
        let category = LedgerFilter.CategoryMatch.category(change.category.id)
        return Evidence(title: change.category.name, groups: [
            Group(title: change.currentInterval.days, part: .confirmed(LedgerFilter(interval: change.currentInterval, category: category))),
            Group(title: change.previousInterval.days, part: .confirmed(LedgerFilter(interval: change.previousInterval, category: category))),
        ])
    }

    static func comparison(_ comparison: SpendingComparison, title: String) -> Evidence {
        Evidence(title: title, groups: [comparison.currentInterval, comparison.previousInterval].map {
            Group(title: $0.days, part: .confirmed(LedgerFilter(interval: $0)))
        })
    }

    /// Each week behind an average.
    static func usual(_ usual: UsualSpending, _ filter: LedgerFilter) -> Evidence {
        Evidence(title: "\(usual.weeks.count) weeks", groups: usual.weeks.flatMap { week in
            var filter = filter
            filter.interval = week.interval
            return [
                Group(title: week.interval.days, part: .confirmed(filter)),
                Group(title: "\(week.interval.days), not counted yet", part: .awaiting(filter)),
            ]
        })
    }

    static func moneyIn(_ interval: DateInterval) -> Evidence {
        Evidence(title: "Money in", groups: [
            Group(title: interval.days, part: .moneyIn(interval, isArriving: false)),
            Group(title: "Not counted yet", part: .moneyIn(interval, isArriving: true)),
        ])
    }

    static func billPayments(_ interval: DateInterval) -> Evidence {
        Evidence(title: "Card bills paid", groups: [Group(title: interval.days, part: .billPayments(interval))])
    }

    static func inReview(_ interval: DateInterval) -> Evidence {
        Evidence(title: "Waiting for you", groups: [Group(title: interval.days, part: .inReview(interval))])
    }

    static func unpriced(_ interval: DateInterval) -> Evidence {
        Evidence(title: "No rupee amount", groups: [Group(title: "Not counted yet", part: .unpriced(interval))])
    }
}

extension DateInterval {
    /// "14 – 20 Dec", with the year unless it is this one. The end is excluded.
    var days: String {
        let last = max(start, end - 1), calendar = Calendar.current
        let hasYear = !calendar.isDate(last, equalTo: .now, toGranularity: .year)
        if calendar.isDate(start, inSameDayAs: last) {
            let format = Date.FormatStyle().day().month(.abbreviated)
            return start.formatted(hasYear ? format.year() : format)
        }
        let format = Date.IntervalFormatStyle().day().month(.abbreviated)
        return (start..<last).formatted(hasYear ? format.year() : format)
    }
}

extension SpendingPeriod {
    /// "14 – 20 Dec" or "December", with the year unless it is this one.
    var title: String {
        guard unit == .month else { return interval.days }
        let isThisYear = Calendar.current.isDate(interval.start, equalTo: .now, toGranularity: .year)
        let format = Date.FormatStyle.dateTime.month(.wide)
        return interval.start.formatted(isThisYear ? format : format.year())
    }
}
