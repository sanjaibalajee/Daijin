import Foundation

/// Dates as Indian banks print them: day first, in Indian time, without saying so.
enum BankDate {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// The start of the day, or `nil` for anything that isn't a real date.
    static func day(from text: String) -> Date? {
        let parts = text.split { "-/ ,.'’".contains($0) }.map(String.init)
        if parts.count == 3, parts[0].count == 4, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) {
            return date(year: year, month: month, day: day)
        }
        guard parts.count == 3, let day = Int(parts[0]), var year = Int(parts[2]) else { return nil }
        guard let month = Int(parts[1]) ?? month(named: parts[1]) else { return nil }
        if year < 100 { year += 2000 }
        return date(year: year, month: month, day: day)
    }

    static func month(named text: String) -> Int? {
        months.firstIndex { text.lowercased().hasPrefix($0) }.map { $0 + 1 }
    }

    static func date(year: Int, month: Int, day: Int) -> Date? {
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else { return nil }
        // The calendar turns 45 December into January. That was a misreading.
        return calendar.dateComponents([.year, .month, .day], from: date) == components ? date : nil
    }

    /// Stands for a day whose time isn't known.
    static func noon(of day: Date) -> Date {
        calendar.date(byAdding: .hour, value: 12, to: calendar.startOfDay(for: day)) ?? day
    }

    /// Whole days from one date to another, as the bank's calendar counts them.
    static func days(from start: Date, to end: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
    }
}

/// A shop's name as a source gave it, made safe to keep.
enum MerchantText {
    private static let longNumber = Pattern("\\d{8,}")
    private static let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:-*"))

    static func clean(_ text: String) -> String {
        let printable = String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) ? " " : $0
        }))
        let trimmed = MailText.flattened(printable).trimmingCharacters(in: edges)
        // A long number in a payee line could be an account.
        return String(MailText.flattened(longNumber.replacing(in: trimmed, with: "")).trimmingCharacters(in: edges).prefix(80))
    }
}
