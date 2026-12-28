import Foundation

/// What a plan is for, told from its time alone. Nobody is asked, and nothing
/// of it is sent.
public enum Meal: String, CaseIterable, Identifiable, Sendable {
    case breakfast, lunch, coffee, dinner

    public var id: Self { self }

    public var name: String { rawValue.capitalized }

    /// When people usually meet for it.
    public var hour: Int {
        switch self {
        case .breakfast: 9
        case .lunch: 13
        case .coffee: 17
        case .dinner: 20
        }
    }

    public init(at date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        self = switch (parts.hour ?? 0) * 60 + (parts.minute ?? 0) {
        // After midnight the evening isn't over yet.
        case ..<(4 * 60): .dinner
        case ..<(11 * 60 + 30): .breakfast
        case ..<(15 * 60 + 30): .lunch
        case ..<(18 * 60 + 30): .coffee
        default: .dinner
        }
    }

    /// What one most likely goes to such a place for.
    public init(for category: PlaceCategory) {
        self = switch category {
        case .cafe, .dessert: .coffee
        case .bakery: .breakfast
        case .restaurant, .bar, .brewery, .other: .dinner
        }
    }
}

/// The times a plan offers before anybody turns a wheel.
public enum PlanTimes {
    public struct Day: Identifiable, Hashable, Sendable {
        /// Its first moment.
        public var date: Date
        /// "Today", "Tomorrow", "Saturday" or "Sunday".
        public var name: String

        public var id: Date { date }
    }

    /// Nobody can be asked to something that starts sooner than this.
    public static let notice: TimeInterval = 30 * 60

    /// Saturday, at the hour that goes with the meal. On a Saturday it is still
    /// today while there is an hour left, and then tomorrow.
    public static func suggested(for meal: Meal, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let isSaturday = calendar.component(.weekday, from: now) == 7
        let saturday = isSaturday ? today : calendar.nextDate(after: now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime) ?? today
        if let time = time(of: meal, on: saturday, calendar: calendar), time >= now + 3600 { return time }
        let sunday = calendar.date(byAdding: .day, value: 1, to: saturday) ?? saturday
        return time(of: meal, on: sunday, calendar: calendar) ?? now + 86_400
    }

    /// Today, tomorrow and the weekend, each once.
    public static func days(now: Date, calendar: Calendar) -> [Day] {
        let today = calendar.startOfDay(for: now)
        func day(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        var all: [Day] = []
        if isAhead(day(1) - 1, now: now) { all.append(Day(date: today, name: "Today")) }
        all.append(Day(date: day(1), name: "Tomorrow"))
        for ahead in 2..<7 {
            switch calendar.component(.weekday, from: day(ahead)) {
            case 7: all.append(Day(date: day(ahead), name: "Saturday"))
            case 1: all.append(Day(date: day(ahead), name: "Sunday"))
            default: break
            }
        }
        return all
    }

    /// `nil` when that is over on that day.
    public static func time(of meal: Meal, on day: Date, now: Date, calendar: Calendar) -> Date? {
        time(of: meal, on: day, calendar: calendar).flatMap { isAhead($0, now: now) ? $0 : nil }
    }

    /// The same hour on another day. Where that has passed, the next meal of
    /// the day, or else the next half hour.
    public static func moved(_ time: Date, to day: Date, now: Date, calendar: Calendar) -> Date {
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        if let same = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day), isAhead(same, now: now) { return same }
        if let meal = Meal.allCases.lazy.compactMap({ self.time(of: $0, on: day, now: now, calendar: calendar) }).first { return meal }
        return Date(timeIntervalSinceReferenceDate: ((now + notice).timeIntervalSinceReferenceDate / 1800).rounded(.up) * 1800)
    }

    /// What the server would take.
    public static func range(now: Date) -> ClosedRange<Date> { now + 60...now + SharedPlan.furthestAhead - 3600 }

    private static func isAhead(_ time: Date, now: Date) -> Bool { time >= now + notice }

    private static func time(of meal: Meal, on day: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: meal.hour, minute: 0, second: 0, of: day)
    }
}

/// How plans, notes and wishes are put into words, the same on every screen.
public struct PlanWords: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var locale: Locale

    public init(now: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) {
        self.now = now
        self.calendar = calendar
        self.locale = locale
    }

    // MARK: - When

    /// "Dinner tonight", "Lunch tomorrow", "Coffee on Saturday", "Dinner on 14 January".
    public func title(_ date: Date) -> String { "\(Meal(at: date, calendar: calendar).name) \(day(date))" }

    /// The same inside a sentence: "dinner tonight".
    public func occasion(_ date: Date) -> String { "\(Meal(at: date, calendar: calendar).rawValue) \(day(date))" }

    public func day(_ date: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case -1: return "yesterday"
        case 0: return Meal(at: date, calendar: calendar) == .dinner ? "tonight" : "today"
        case 1: return "tomorrow"
        case 2..<7: return "on \(date.formatted(style.weekday(.wide)))"
        default: return "on \(date.formatted(style.day().month(.wide)))"
        }
    }

    /// "Saturday, 2 January, 8:00 PM", in the order the iPhone's region writes it.
    public func moment(_ date: Date) -> String { date.formatted(style.weekday(.wide).day().month(.wide).hour().minute()) }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    // MARK: - Who

    /// "Ask Asha", "Ask Asha and Kabir", "Ask 3 friends".
    public static func ask(_ names: [String]) -> String {
        names.count > 2 ? "Ask \(names.count) friends" : "Ask \(list(names))"
    }

    /// "You and Asha are in", "Kabir hasn’t said", "Rohan can’t".
    public static func said(_ answer: SharedPlan.Answer?, _ others: [String], andMe: Bool) -> String {
        let who = list((andMe ? ["You"] : []) + others)
        let isOne = others.count == 1 && !andMe
        return switch answer {
        case .in?: "\(who) \(isOne ? "is" : "are") in"
        case nil: "\(who) \(isOne ? "hasn’t" : "haven’t") said"
        case .out?: "\(who) can’t"
        }
    }

    /// "Asha", "You and Asha", "You, Asha and 3 more".
    public static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2, 3: names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    // MARK: - Where

    /// "You and Asha both want to go to Amethyst"
    public static func want(_ friends: [String], place: String) -> String {
        "\(list(["You"] + friends)) \(friends.count == 1 ? "both" : "all") want to go to \(place)"
    }

    /// Why a place is proposed.
    public static func why(_ reason: PlanIdea.Reason, _ friends: [String]) -> String {
        switch reason {
        case .bothWant: "\(list(["You"] + friends)) want to go"
        case .theyKeepGoingBack: "\(list(friends)) \(friends.count == 1 ? "keeps" : "keep") going back"
        case .newToAll: friends.isEmpty ? "You want to go" : "\(list(friends)) \(friends.count == 1 ? "wants" : "want") to go"
        case .youKeepGoingBack: "You keep going back"
        }
    }

    // MARK: - For someone without Daijin

    /// A place as an invitation names it.
    public struct Spot: Hashable, Sendable {
        public var name: String
        public var area: String?

        public init(name: String, area: String? = nil) {
            self.name = name
            self.area = area
        }

        fileprivate var words: String { [name, area].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }
    }

    /// A plan as plain text for a chat: what, when and where. It takes no
    /// people, so it can't say who else was asked, and the map is asked for the
    /// name, because the spot may be where a friend took their photo.
    public func invitation(_ date: Date, at spots: [Spot]) -> String {
        var lines = ["\(Meal(at: date, calendar: calendar).name), \(moment(date))", places(spots)]
        if spots.count == 1, var link = URLComponents(string: "https://maps.apple.com/") {
            link.queryItems = [URLQueryItem(name: "q", value: spots[0].words)]
            if let url = link.url { lines.append(url.absoluteString) }
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// "Amethyst, Royapettah" for one, "Amethyst or Neithal" for several.
    public func places(_ spots: [Spot]) -> String {
        guard spots.count > 1 else { return spots.first?.words ?? "" }
        return spots.dropLast().map(\.name).joined(separator: ", ") + " or " + spots[spots.count - 1].name
    }
}
