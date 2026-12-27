import Foundation

/// A time of year a city eats by. The days are the same every year, on
/// purpose: a season that began a day late somewhere is not worth a server.
public enum Season: String, Codable, Sendable, CaseIterable {
    case monsoon, margazhi, pongal, mango, rajyotsava

    public var name: String {
        switch self {
        case .monsoon: "Monsoon"
        case .margazhi: "Margazhi"
        case .pongal: "Pongal"
        case .mango: "Mango season"
        case .rajyotsava: "Rajyotsava"
        }
    }

    /// Month and day, both ends included.
    private struct Span {
        var from: (month: Int, day: Int)
        var to: (month: Int, day: Int)
    }

    /// `nil` where a city doesn't have the season.
    private func span(in city: City) -> Span? {
        switch (self, city) {
        // The southwest monsoon waters Bengaluru, the northeast one Chennai.
        case (.monsoon, .bengaluru): Span(from: (6, 1), to: (9, 30))
        case (.monsoon, .chennai): Span(from: (10, 1), to: (12, 31))
        // The Tamil month starts on 16 December and ends on the 13th or the
        // 14th of January, the day before Pongal. The 13th is always in it.
        case (.margazhi, .chennai): Span(from: (12, 16), to: (1, 13))
        // Four days around the 14th or the 15th.
        case (.pongal, .chennai): Span(from: (1, 14), to: (1, 17))
        case (.mango, _): Span(from: (4, 1), to: (6, 30))
        // The state's day is 1 November, and it is kept all week.
        case (.rajyotsava, .bengaluru): Span(from: (11, 1), to: (11, 7))
        case (.margazhi, .bengaluru), (.pongal, .bengaluru), (.rajyotsava, .chennai): nil
        }
    }

    /// The year the season began that this moment is in, or `nil` outside it.
    /// Days are India's, wherever the iPhone is.
    public func year(of date: Date, in city: City) -> Int? {
        guard let span = span(in: city) else { return nil }
        let day = Self.india.dateComponents([.year, .month, .day], from: date)
        guard let year = day.year, let month = day.month, let number = day.day else { return nil }
        let now = (month, number)
        if span.from <= span.to { return now >= span.from && now <= span.to ? year : nil }
        // Over New Year: January belongs to the season that began in December.
        if now >= span.from { return year }
        return now <= span.to ? year - 1 : nil
    }

    /// "2026", or "2026–27" for one that goes over New Year.
    public func label(year: Int) -> String {
        self == .margazhi ? "\(year)–\(String(format: "%02d", (year + 1) % 100))" : "\(year)"
    }

    private static let india: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        return calendar
    }()
}

/// The first photo of a season in a city. Worked out from the visits like every
/// stamp, so earlier years are there by themselves and a deleted visit takes
/// its stamp along. What isn't there is never listed.
public struct SeasonStamp: Identifiable, Hashable, Sendable {
    public var season: Season
    public var city: City
    /// The year it began.
    public var year: Int
    /// The visit that earned it.
    public var visitID: Visit.ID
    public var earnedAt: Date

    public var id: String { "\(season.rawValue).\(city.rawValue).\(year)" }
    /// "Chennai 2026"
    public var whereAndWhen: String { "\(city.name) \(season.label(year: year))" }

    /// Every one these visits hold, oldest first.
    public static func stamps(from visits: [Visit], places: [Place]) -> [SeasonStamp] {
        let cities = Dictionary(places.compactMap { place in place.city.map { (place.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var stamps: [String: SeasonStamp] = [:]
        let photographed = visits.filter { !$0.isDeleted && $0.moment != nil }
        for visit in photographed.sorted(by: { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }) {
            guard let city = visit.placeID.flatMap({ cities[$0] }) else { continue }
            for season in Season.allCases {
                guard let year = season.year(of: visit.startedAt, in: city) else { continue }
                let stamp = SeasonStamp(season: season, city: city, year: year, visitID: visit.id, earnedAt: visit.startedAt)
                if stamps[stamp.id] == nil { stamps[stamp.id] = stamp }
            }
        }
        return stamps.values.sorted { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) }
    }
}
