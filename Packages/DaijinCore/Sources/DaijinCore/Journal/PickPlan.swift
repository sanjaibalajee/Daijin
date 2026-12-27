import Foundation

/// A place the cat could go to: one the user hasn't been to yet.
public struct PickCandidate: Hashable, Sendable {
    /// Why it is worth a day.
    public enum Reason: Int, Hashable, Codable, Sendable, CaseIterable {
        /// A friend has been there.
        case friend
        /// On the user's own "Want to go" list.
        case saved
        /// Well known in the city.
        case starter
    }

    public var place: Place.ID
    public var reason: Reason

    public init(_ place: Place.ID, _ reason: Reason) {
        self.place = place
        self.reason = reason
    }
}

/// One new place a day, for today and the six days after it.
///
/// Worked out on the phone, from places the user hasn't been to. A day keeps
/// its place once it has one, so what a reminder says in the morning is what
/// the map shows in the evening. Nothing counts days in a row, and a day
/// nobody looked at leaves no trace.
public struct PickPlan: Codable, Hashable, Sendable {
    public static let length = 7
    /// A place doesn't come back for this many picks.
    static let memory = 40

    public struct Day: Codable, Hashable, Sendable {
        /// The day's first moment, on the clock the plan was last filled by.
        public internal(set) var date: Date
        public internal(set) var place: Place.ID
        /// `nil` for a day planned before this was kept.
        public internal(set) var reason: PickCandidate.Reason?
        /// The day itself, which is the same wherever the iPhone is.
        var on: Number?
    }

    /// A day by its name and not by a moment, which would be of one time zone.
    struct Number: Codable, Hashable, Comparable, Sendable {
        var year: Int
        var month: Int
        var day: Int

        init(_ date: Date, _ calendar: Calendar) {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            year = parts.year ?? 0
            month = parts.month ?? 0
            day = parts.day ?? 0
        }

        /// Its first moment.
        func start(_ calendar: Calendar) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day)).map { calendar.startOfDay(for: $0) }
        }

        static func < (one: Number, other: Number) -> Bool { (one.year, one.month, one.day) < (other.year, other.month, other.day) }
    }

    public private(set) var days: [Day] = []
    /// Places of days gone by, newest last.
    private var past: [Place.ID] = []

    public init() {}

    /// The place of the day `date` is in.
    public func pick(on date: Date, calendar: Calendar) -> Place.ID? { day(on: date, calendar: calendar)?.place }

    /// The same with why it was picked.
    public func day(on date: Date, calendar: Calendar) -> Day? {
        let number = Number(date, calendar)
        return days.first { ($0.on ?? Number($0.date, calendar)) == number }
    }

    /// Fills the week from `candidates`. Today stays as it is, also after the
    /// user saved the place or went there. A later day gives its place up when
    /// that is no candidate any more, and any day one that has shut.
    public mutating func extend(from candidates: [PickCandidate], closed: Set<Place.ID> = [], now: Date, calendar: Calendar) {
        let candidates = candidates.filter { !closed.contains($0.place) }
        let start = calendar.startOfDay(for: now), today = Number(now, calendar)
        let open = Set(candidates.map(\.place))
        // A plan made in another time zone keeps its days.
        for index in days.indices {
            let on = days[index].on ?? Number(days[index].date, calendar)
            days[index].on = on
            days[index].date = on.start(calendar) ?? days[index].date
        }
        func isBefore(_ day: Day) -> Bool { day.on.map { $0 < today } ?? false }
        past = (past + days.filter(isBefore).map(\.place)).suffix(Self.memory)
        days = days.filter { !closed.contains($0.place) && !isBefore($0) && ($0.on == today || open.contains($0.place)) }
        for offset in 0..<Self.length {
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let on = Number(date, calendar)
            guard !days.contains(where: { $0.on == on }) else { continue }
            let planned = Set(days.map(\.place))
            let free = candidates.filter { !planned.contains($0.place) }
            // In a short list the oldest come round again.
            let fresh = free.filter { !past.contains($0.place) }
            guard let choice = Self.choose(from: fresh.isEmpty ? free : fresh, day: on) else { continue }
            days.append(Day(date: calendar.startOfDay(for: date), place: choice.place, reason: choice.reason, on: on))
        }
        days.sort { $0.date < $1.date }
    }

    /// Another place for today, because the user asked for one. The one it had
    /// doesn't come back for a while, or changes places with the days after it
    /// where nothing new is left. Returns `false` when there is no other.
    @discardableResult
    public mutating func another(from candidates: [PickCandidate], closed: Set<Place.ID> = [], now: Date, calendar: Calendar) -> Bool {
        extend(from: candidates, closed: closed, now: now, calendar: calendar)
        let today = Number(now, calendar)
        guard let index = days.firstIndex(where: { $0.on == today }) else { return false }
        let planned = Set(days.map(\.place))
        let fresh = candidates.filter { !closed.contains($0.place) && !planned.contains($0.place) && !past.contains($0.place) }
        if let choice = Self.choose(from: fresh, day: today) {
            past = (past + [days[index].place]).suffix(Self.memory)
            days[index].place = choice.place
            days[index].reason = choice.reason
            return true
        }
        guard days.count > 1 else { return false }
        let old = days
        for place in days.indices {
            days[place].place = old[(place + 1) % old.count].place
            days[place].reason = old[(place + 1) % old.count].reason
        }
        return true
    }

    /// Another city: the week starts over there.
    public mutating func startOver() {
        past = (past + days.map(\.place)).suffix(Self.memory)
        days = []
    }

    /// The reasons take turns, so the week is a mix as far as there is one.
    private static func choose(from candidates: [PickCandidate], day: Number) -> PickCandidate? {
        let day = day.year * 372 + day.month * 31 + day.day
        let turn = PickCandidate.Reason.allCases
        for step in turn.indices {
            let reason = turn[(day + step) % turn.count]
            let best = candidates.filter { $0.reason == reason }.min { hash($0.place, day) < hash($1.place, day) }
            if let best { return best }
        }
        return nil
    }

    /// The same on every launch, which Swift's own hash is not.
    private static func hash(_ place: Place.ID, _ day: Int) -> UInt64 {
        "\(day).\(place.rawValue)".utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}
