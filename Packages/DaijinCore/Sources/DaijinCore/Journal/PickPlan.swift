import Foundation

/// A place the cat could go to: one the user hasn't been to yet.
public struct PickCandidate: Hashable, Sendable {
    /// Why it is worth a day.
    public enum Reason: Int, Hashable, Sendable, CaseIterable {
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
        /// The day's first moment.
        public var date: Date
        public var place: Place.ID
    }

    public private(set) var days: [Day] = []
    /// Places of days gone by, newest last.
    private var past: [Place.ID] = []

    public init() {}

    /// The place of the day `date` is in.
    public func pick(on date: Date, calendar: Calendar) -> Place.ID? {
        days.first { calendar.isDate($0.date, inSameDayAs: date) }?.place
    }

    /// Fills the week from `candidates`. Today stays as it is, also after the
    /// user saved the place or went there. A later day gives its place up when
    /// that is no candidate any more, and any day one that has shut.
    public mutating func extend(from candidates: [PickCandidate], closed: Set<Place.ID> = [], now: Date, calendar: Calendar) {
        let candidates = candidates.filter { !closed.contains($0.place) }
        let today = calendar.startOfDay(for: now)
        let open = Set(candidates.map(\.place))
        past = (past + days.filter { $0.date < today }.map(\.place)).suffix(Self.memory)
        days = days.filter { !closed.contains($0.place) && ($0.date == today || $0.date > today && open.contains($0.place)) }
        for offset in 0..<Self.length {
            guard let date = calendar.date(byAdding: .day, value: offset, to: today), !days.contains(where: { $0.date == date }) else { continue }
            let planned = Set(days.map(\.place))
            let free = candidates.filter { !planned.contains($0.place) }
            // In a short list the oldest come round again.
            let fresh = free.filter { !past.contains($0.place) }
            guard let place = Self.choose(from: fresh.isEmpty ? free : fresh, day: Self.number(of: date, calendar)) else { continue }
            days.append(Day(date: date, place: place))
        }
        days.sort { $0.date < $1.date }
    }

    /// Another city: the week starts over there.
    public mutating func startOver() {
        past = (past + days.map(\.place)).suffix(Self.memory)
        days = []
    }

    /// The reasons take turns, so the week is a mix as far as there is one.
    private static func choose(from candidates: [PickCandidate], day: Int) -> Place.ID? {
        let turn = PickCandidate.Reason.allCases
        for step in turn.indices {
            let reason = turn[(day + step) % turn.count]
            let best = candidates.filter { $0.reason == reason }.min { hash($0.place, day) < hash($1.place, day) }
            if let best { return best.place }
        }
        return nil
    }

    private static func number(of date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 372 + (parts.month ?? 0) * 31 + (parts.day ?? 0)
    }

    /// The same on every launch, which Swift's own hash is not.
    private static func hash(_ place: Place.ID, _ day: Int) -> UInt64 {
        "\(day).\(place.rawValue)".utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}
