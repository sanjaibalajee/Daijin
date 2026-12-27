import Foundation

/// The words on a picture of one visit, for a chat or a story. There is no
/// field for what it cost, for the day or for where exactly it was, so none of
/// them can be drawn. The photo itself is handed to the drawing beside these.
public struct VisitPicture: Hashable, Codable, Sendable {
    public var place: String
    /// What the user had, without anything in it that reads as a price.
    public var had: String
    /// The part of town.
    public var area: String?
    /// "December 2026", and never finer.
    public var month: String

    public init(place: Place, note: String, area: String?, startedAt: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) {
        self.place = place.name
        had = Self.withoutPrices(note)
        self.area = area
        var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        format = format.month(.wide).year()
        month = startedAt.formatted(format)
    }

    /// Every word on the picture, for VoiceOver.
    public var words: [String] { [place, had, area ?? "", month].filter { !$0.isEmpty } }

    /// A note is the user's own line, and some write the bill into it. The
    /// part between two commas that names a price stays behind.
    static func withoutPrices(_ note: String) -> String {
        // "1,250" is one number and not two parts.
        let whole = note.replacing(#/(\d),(?=\d)/#) { "\($0.output.1)" }
        guard whole.contains(price) else { return note }
        return whole.split(whereSeparator: { ",;\n".contains($0) })
            .filter { !$0.contains(price) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: ", ")
    }

    private static var price: Regex<Substring> { #/₹|\d\s*\/-|(?i:\b(?:rs|inr)\b|\brupees?\b|\b(?:rs|inr)\.?\s*\d|\d\s*(?:rs|inr|rupees?)\b)/# }
}
