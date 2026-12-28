import Foundation

/// Finds visits by what was written, the place, its area, who was there, and
/// the month. Built once when the search opens and then asked with every
/// letter, so it has to answer at once for thousands of visits.
///
/// Every word typed has to be found, in any of these. A word counts from its
/// first letters on, and as the singular or plural of itself.
public struct JournalSearch: Sendable {
    /// "Filter coffee · 19 visits · 8 places"
    public struct Found: Equatable, Sendable {
        public var title: String
        /// Newest first.
        public var rows: [JournalRow]

        public var placeCount: Int { Set(rows.compactMap(\.visit.placeID)).count }
        /// For what it came to: `LedgerStore.visitSpending(for:)`.
        public var visitIDs: [Visit.ID] { rows.map(\.id) }
    }

    /// One word and the rows that have it.
    private struct Entry {
        var word: String
        var stem: String
        var rows: [Int]
    }

    private let rows: [JournalRow]
    private let entries: [Entry]
    /// Every dish written, most often first.
    private let dishes: [Dish]

    public var isEmpty: Bool { rows.isEmpty }

    /// - Parameters:
    ///   - visits: Newest first. Deleted ones are left out.
    ///   - names: Who was at each visit.
    ///   - atlas: Knows the town of a place outside the launch cities.
    public init(
        visits: [Visit], places: [Place], names: [Visit.ID: [String]] = [:], catalogue: SeedCatalogue = .empty, atlas: TownAtlas? = nil, calendar: Calendar
    ) {
        let live = visits.filter { !$0.isDeleted }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows = live.map { JournalRow(visit: $0, place: $0.placeID.flatMap { byID[$0] }) }
        dishes = JournalStore.dishes(in: live)

        // The same words come up again and again, so each text is read once.
        var known: [String: [String]] = [:]
        func words(_ text: String) -> [String] {
            if let words = known[text] { return words }
            let words = PlainText.words(text)
            known[text] = words
            return words
        }
        let finder = AreaFinder(catalogue: catalogue, places: places)
        let spots = byID.mapValues { place in
            let town = place.city?.name ?? atlas?.town(at: place.coordinate)?.name
            return Set(words(place.name) + words(place.neighbourhood ?? "") + words(finder.area(of: place) ?? "") + words(town ?? ""))
        }
        // In the user's own language, and in English.
        var english = Calendar(identifier: .gregorian)
        english.locale = Locale(identifier: "en")
        let months = (0..<12).map { month in
            Set([calendar.monthSymbols, english.monthSymbols].flatMap { $0.indices.contains(month) ? words($0[month]) : [] })
        }

        var found: [String: [Int]] = [:]
        for (index, row) in rows.enumerated() {
            var all = Set(words(row.visit.note))
            if let place = row.place { all.formUnion(spots[place.id] ?? []) }
            for name in names[row.id] ?? [] { all.formUnion(words(name)) }
            let day = row.visit.localDay(in: calendar)
            if let month = day.month, months.indices.contains(month - 1) { all.formUnion(months[month - 1]) }
            if let year = day.year { all.insert(String(year)) }
            for word in all { found[word, default: []].append(index) }
        }
        entries = found.map { Entry(word: $0.key, stem: Dish.stem($0.key), rows: $0.value) }
    }

    /// `nil` when nothing was typed yet.
    public func find(_ typed: String) -> Found? {
        let all = PlainText.words(typed)
        guard !all.isEmpty else { return nil }
        // "Dosa with Amma in December": the small words join and name nothing.
        let telling = all.filter { !Self.joining.contains($0) }
        var hits: [Bool]?
        for word in telling.isEmpty ? all : telling {
            let stem = Dish.stem(word)
            var here = Array(repeating: false, count: rows.count)
            for entry in entries where entry.word.hasPrefix(word) || entry.stem == stem {
                for row in entry.rows { here[row] = true }
            }
            if let before = hits { for index in here.indices where !before[index] { here[index] = false } }
            hits = here
        }
        let key = Dish.key(typed), line = PlainText.line(typed)
        return Found(
            title: dishes.first { $0.id == key }?.name ?? line.prefix(1).uppercased() + line.dropFirst(),
            rows: rows.indices.filter { hits?[$0] == true }.map { rows[$0] }
        )
    }

    /// The dishes to offer before anything is typed, each with as many visits
    /// as a tap on it will find.
    public func usual(limit: Int = 8) -> [Dish] {
        dishes.prefix(limit).map { dish in
            Dish(id: dish.id, name: dish.name.prefix(1).uppercased() + dish.name.dropFirst(), visitCount: find(dish.name)?.rows.count ?? dish.visitCount)
        }
        .enumerated().sorted { ($1.element.visitCount, $0.offset) < ($0.element.visitCount, $1.offset) }.map(\.element)
    }

    private static let joining: Set<String> = ["with", "at", "in", "on", "and", "the", "from", "of", "my"]
}

extension JournalStore {
    public func search(
        catalogue: SeedCatalogue = .empty, atlas: TownAtlas? = nil, calendar: Calendar, records: JournalRecords? = nil
    ) async throws -> JournalSearch {
        let records = try await known(records), names = try await companionNames()
        return JournalSearch(visits: records.visits, places: records.places, names: names, catalogue: catalogue, atlas: atlas, calendar: calendar)
    }
}
