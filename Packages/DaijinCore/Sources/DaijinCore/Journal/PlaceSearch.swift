import Foundation

/// Finds places by what people type: a name or part of one, another name it
/// goes by ("A2B"), its brand, its part of town, its city, or what kind of
/// place it is ("ice cream"). Every word has to be found in one of these.
public enum PlaceSearch {
    /// The user's own places that match, the best first: by how well they
    /// match, then the nearest, then by name.
    ///
    /// - Parameters:
    ///   - catalogue: Knows the other names of the starter places among them.
    ///   - atlas: Knows the town of a place outside the launch cities.
    public static func places(
        _ places: [Place], matching typed: String, near: Coordinate? = nil, catalogue: SeedCatalogue = .empty, atlas: TownAtlas? = nil
    ) -> [Place] {
        guard let asked = Asked(typed) else { return [] }
        return places.compactMap { place -> Hit<Place>? in
            let seed = catalogue.place(for: place.id)
            let names = [place.name] + (seed?.altNames ?? []) + [seed?.brand].compactMap(\.self)
            return asked.match(names: names, area: place.neighbourhood, town: place.city?.name ?? atlas?.town(at: place.coordinate)?.name, kind: place.category).map {
                Hit(found: place, match: $0, distance: near?.distance(to: place.coordinate) ?? 0, score: 0, name: place.name, id: place.id.rawValue)
            }
        }
        .sorted(by: <).map(\.found)
    }

    fileprivate struct Hit<Found>: Comparable {
        var found: Found
        var match: Match
        /// Metres, or zero where nobody said from where.
        var distance: Double
        var score: Double
        var name: String
        var id: String

        static func < (one: Hit, other: Hit) -> Bool {
            if one.match != other.match { return one.match < other.match }
            if one.distance != other.distance { return one.distance < other.distance }
            if one.score != other.score { return one.score > other.score }
            return (one.name, one.id) < (other.name, other.id)
        }

        static func == (one: Hit, other: Hit) -> Bool { !(one < other) && !(other < one) }
    }

    /// The best first.
    fileprivate enum Match: Int, Comparable {
        /// A name begins with what was typed.
        case begins
        /// Every word typed begins a word of one name.
        case words
        /// It is somewhere inside a name.
        case inside
        /// By its area, its city or its kind, or by some of each.
        case about

        static func < (one: Match, other: Match) -> Bool { one.rawValue < other.rawValue }
    }

    /// What was typed, taken apart once for all the places.
    fileprivate struct Asked {
        private let words: [(word: String, stem: String)]
        private let joined: String

        init?(_ typed: String) {
            let all = PlainText.words(typed)
            guard !all.isEmpty else { return nil }
            words = all.map { ($0, Dish.stem($0)) }
            joined = all.joined()
        }

        /// - Parameter town: Only looked up for a place that isn't found by its name.
        func match(names: [String], area: String?, town: @autoclosure () -> String?, kind: PlaceCategory) -> Match? {
            let names = names.map(PlainText.words)
            if names.contains(where: { $0.joined().hasPrefix(joined) }) { return .begins }
            if names.contains(where: { name in words.allSatisfy { asked in name.contains { Self.fits(asked, $0) } } }) { return .words }
            if joined.count >= 3, names.contains(where: { $0.joined().contains(joined) }) { return .inside }
            var around: [String] = names.flatMap(\.self)
            if let area { around += PlainText.words(area) }
            if let town = town() { around += PlainText.words(town) + (TownAtlas.foldedNames[town] ?? []) }
            let kinds = PlaceSearch.kindWords(kind)
            let isAbout = words.allSatisfy { asked in
                // Two letters begin too many kinds of place.
                around.contains { Self.fits(asked, $0) } || asked.word.count >= 3 && kinds.contains { Self.fits(asked, $0) }
            }
            return isAbout ? .about : nil
        }

        private static func fits(_ asked: (word: String, stem: String), _ word: String) -> Bool {
            word.hasPrefix(asked.word) || Dish.stem(word) == asked.stem
        }
    }

    /// What people call this kind of place, or go there for.
    fileprivate static func kindWords(_ kind: PlaceCategory) -> [String] {
        switch kind {
        case .cafe: ["cafe", "coffee", "kaapi", "tea", "chai", "espresso"]
        case .restaurant: ["restaurant", "food", "lunch", "dinner", "meals"]
        case .bakery: ["bakery", "bread", "cake", "pastry", "croissant"]
        case .dessert: ["dessert", "ice", "cream", "icecream", "gelato", "kulfi", "sweet", "cake"]
        case .bar: ["bar", "pub", "drinks", "cocktail", "beer", "wine"]
        case .brewery: ["brewery", "microbrewery", "brewpub", "beer", "pub", "drinks"]
        case .other: []
        }
    }
}

extension SeedCatalogue {
    /// Starter places that match what was typed: the best match first, then the
    /// nearest, then the best known. See `PlaceSearch`.
    ///
    /// - Parameter near: Where the map is. Left out, the best known come first.
    public func search(_ typed: String, near: Coordinate? = nil, limit: Int = 30) -> [SeedPlace] {
        guard let asked = PlaceSearch.Asked(typed) else { return [] }
        return places.compactMap { seed -> PlaceSearch.Hit<SeedPlace>? in
            asked.match(names: [seed.name] + seed.altNames + [seed.brand].compactMap(\.self), area: seed.neighbourhood, town: seed.city.name, kind: seed.category)
                .map {
                    PlaceSearch.Hit(
                        found: seed, match: $0, distance: near?.distance(to: seed.coordinate) ?? 0, score: seed.score, name: seed.name, id: seed.id
                    )
                }
        }
        .sorted(by: <).prefix(limit).map(\.found)
    }
}
