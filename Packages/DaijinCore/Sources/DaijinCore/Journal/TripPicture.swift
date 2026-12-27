import Foundation

/// The words on a picture of a trip, or of the user and somebody they go out with. There is no field for what it cost, for a
/// day or for the name of a place, so none of them can be drawn. People are on
/// it only when the user put them there.
public struct TripPicture: Hashable, Codable, Sendable {
    public var title: String
    /// "April 2026" or "Since April 2026", and never finer.
    public var month: String
    /// "4 days", "3 places"
    public var counts: [String]
    /// "With Amma and Appa"
    public var with: String?

    /// - Parameter names: Who the user wants on it. Left out, nobody is.
    public init(_ story: TripStory, with names: [String] = [], calendar: Calendar, locale: Locale = .autoupdatingCurrent) {
        let own = VisitPicture.withoutPrices(story.name)
        title = own.isEmpty ? story.trip.name : own
        month = Self.months(from: story.trip.start, to: story.trip.end, calendar: calendar, locale: locale)
        let days = story.trip.dayCount, places = story.trip.placeCount
        counts = [days == 1 ? "1 day" : "\(days) days", places == 1 ? "1 place" : "\(places) places"]
        with = names.isEmpty ? nil : "With \(names.formatted(.list(type: .and).locale(locale)))"
    }

    /// "Amma and me", for the photos of the two together.
    public init(of name: String, visits: Int, places: Int, since: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) {
        title = "\(VisitPicture.withoutPrices(name)) and me"
        month = "Since \(Self.months(from: since, to: since, calendar: calendar, locale: locale))"
        counts = [visits == 1 ? "1 visit" : "\(visits) visits", places == 1 ? "1 place" : "\(places) places"]
    }

    /// Every word on the picture, for VoiceOver.
    public var words: [String] { [title, month] + counts + [with].compactMap(\.self) }

    private static func months(from start: Date, to end: Date, calendar: Calendar, locale: Locale) -> String {
        var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        format = format.month(.wide).year()
        let first = start.formatted(format), last = end.formatted(format)
        return first == last ? first : "\(first) – \(last)"
    }
}
