import DaijinCore
import SwiftUI

/// How a trip and a town are put in words, the same on every page.
enum TravelWords {
    static func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }
    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
    static func trips(_ count: Int) -> String { count == 1 ? "1 trip" : "\(count) trips" }

    /// "24 – 27 Apr 2026"
    static func dates(_ trip: Trip) -> String { dates(from: trip.start, to: trip.end) }

    static func dates(from start: Date, to end: Date) -> String {
        guard end > start, !Calendar.current.isDate(start, inSameDayAs: end) else {
            return start.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return (start..<end).formatted(.interval.day().month(.abbreviated).year())
    }

    static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).year()) }

    /// "India"
    static func country(_ code: String) -> String { Locale.current.localizedString(forRegionCode: code) ?? code }

    /// "Goa and Hampi"
    static func list(_ words: [String]) -> String { words.formatted(.list(type: .and)) }
}

extension CityStripContent {
    /// - Parameter trips: How many went there. None for a town the user lives in.
    init(_ page: TownPage, trips: Int, photos: [ViewedPhoto]) {
        self.init(
            id: page.id, name: page.town.name,
            facts: [trips > 0 ? TravelWords.trips(trips) : nil, Counted.places(page.placeCount), TravelWords.month(page.lastAt)].compactMap(\.self),
            photos: photos
        )
    }
}

extension TripSpreadContent {
    init(_ story: TripStory) {
        let count = story.photos.count
        self.init(
            id: story.id, name: story.name,
            facts: [TravelWords.dates(story.trip), TravelWords.days(story.trip.dayCount), count > 0 ? TravelWords.photos(count) : nil].compactMap(\.self),
            photos: story.highlights(PhotoSpread.most).viewed()
        )
    }
}

extension TravelMap {
    /// The way of a trip, with a dot for each of its places.
    init(_ story: TripStory) {
        let stops = story.trip.stops
        let names = Dictionary(story.entries.compactMap { entry in entry.row.place.map { ($0.id.rawValue, $0.name) } }, uniquingKeysWith: { first, _ in first })
        self.init(
            dots: Self.dots(stops, names: names), way: stops.compactMap(\.spot),
            spoken: "Map of the way, \(TravelWords.list(story.trip.towns.map(\.name))), \(Counted.places(story.trip.placeCount))"
        )
    }

    /// Each place once.
    static func dots(_ stops: [TravelStop], names: [String: String]) -> [TravelDot] {
        var seen: Set<String> = []
        return stops.compactMap { stop in
            guard let spot = stop.spot, seen.insert(stop.place).inserted else { return nil }
            return TravelDot(id: stop.place, name: names[stop.place] ?? "", coordinate: spot)
        }
    }
}

/// A friend who has been there, on one line that opens their page.
struct TravellerRow: View {
    var person: SocialProfile
    var words: String
    var open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.medium) {
                PersonMark(person.displayName, picture: person.avatarPath, side: 40)
                let line = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
                line {
                    Text(person.displayName).frame(maxWidth: .infinity, alignment: .leading)
                    Text(words).type(.sub).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.vertical, Space.small)
            .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens their page")
        .accessibilityIdentifier("travel-friend")
    }
}
