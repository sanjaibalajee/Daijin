import Foundation

/// How a friend's visit from before is told, in today's round and on the
/// widget: "Asha was here in October". Never the day, which would only say
/// how long nothing came.
public enum EarlierWords {
    /// "this month", "in October", and from another year "in October 2025".
    public static func when(_ date: Date, now: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .month) { return "this month" }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide)
        return "in \(date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year()))"
    }

    /// "Asha was here in October", or for a table "You and Asha were here in October".
    public static func here(_ firstName: String, isTogether: Bool, _ date: Date, now: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        "\(isTogether ? "You and \(firstName) were" : "\(firstName) was") here \(when(date, now: now, calendar: calendar, locale: locale))"
    }
}
