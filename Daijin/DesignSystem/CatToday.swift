import DaijinCore
import Foundation

/// What the cat is up to at a place on a day. The same all day long.
enum CatToday: Hashable {
    case still(CatArt)
    case moving(CatMotion.Clip)

    init(at place: Place, on date: Date) {
        let day = Self.india.dateComponents([.year, .month, .day], from: date)
        let number = Self.india.ordinality(of: .day, in: .era, for: date) ?? 0
        let choices = Self.festival(day).map { [.still($0)] } ?? Self.choices(at: place, on: date)
        self = choices[number % choices.count]
    }

    private static func choices(at place: Place, on date: Date) -> [CatToday] {
        func isNow(_ season: Season) -> Bool { place.city.map { season.year(of: date, in: $0) != nil } ?? false }
        return switch place.category {
        case .cafe: [.moving(.sipCoffee), .still(.chai)]
        case .restaurant: [.moving(.eat), .still(.biryani), .still(.thali), .still(.paniPuri), .still(.samosa), .still(.dosa)]
        case .bakery: [.still(.cake), .still(.samosa)]
        case .dessert: isNow(.mango) ? [.still(.mango), .still(.iceCream)] : [.still(.iceCream), .still(.cake)]
        case .bar, .brewery: [.still(.juice)]
        case .other: isNow(.monsoon) ? [.still(.paperBoat), .moving(.lookAround)] : [.moving(.lookAround), .moving(.takePhoto), .still(.cricket)]
        }
    }

    private static func festival(_ day: DateComponents) -> CatArt? {
        guard let year = day.year, let month = day.month, let number = day.day else { return nil }
        switch (month, number) {
        case (12, 24...26): return .starLantern
        case (12, 31), (1, 1): return .partyHat
        default: break
        }
        // These two go by the moon. A year that isn't here just has no drawing.
        return switch (year, month, number) {
        case (2027, 3, 22), (2028, 3, 11), (2029, 3, 1): .colours
        case (2027, 10, 29), (2028, 10, 17), (2029, 11, 5): .diya
        default: nil
        }
    }

    private static let india: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        return calendar
    }()
}
