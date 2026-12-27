import Foundation

/// Finds what friends shared by what they had, the place, its area or town,
/// who it was and the month: "biryani", "Goa", "Asha dosa". Built once when the
/// search opens and asked with every letter. Nothing typed leaves the phone.
///
/// Every word has to be found, each in any of these. A word counts from its
/// first letters on, and as the singular or plural of itself, as in the journal.
public struct FriendSearch: Sendable {
    /// One visit with the names the phone has put to it. An Apple place has
    /// none of its own, so whoever builds the search brings them along.
    public struct Shared: Hashable, Sendable {
        public var item: FeedItem
        public var place: String?
        public var area: String?
        public var town: String?

        public init(_ item: FeedItem, place: String? = nil, area: String? = nil, town: String? = nil) {
            self.item = item
            self.place = place ?? item.placeName
            self.area = area
            self.town = town
        }
    }

    public struct Found: Equatable, Sendable {
        /// The dish as it is usually written, or what was typed.
        public var title: String
        /// Friends of that name, also those who have shared nothing.
        public var friends: [SocialProfile]
        /// Newest first.
        public var items: [FeedItem]
        public var placeCount: Int
        /// How many friends these visits are of.
        public var personCount: Int

        public var isEmpty: Bool { friends.isEmpty && items.isEmpty }
    }

    private struct Entry {
        var word: String
        var stem: String
        var rows: [Int]
    }

    private let items: [FeedItem]
    /// For each visit the place it was at, whoever wrote it down.
    private let places: [Int]
    private let entries: [Entry]
    private let friends: [(profile: SocialProfile, words: [String])]
    private let dishes: [Dish]

    public var isEmpty: Bool { items.isEmpty }

    public init(_ shared: [Shared], friends: [SocialProfile], calendar: Calendar) {
        let shared = shared.sorted { ($1.item.visit.visitedAt, $0.item.id.rawValue) < ($0.item.visit.visitedAt, $1.item.id.rawValue) }
        items = shared.map(\.item)
        var index = PlaceIndex()
        places = items.map { index.add(PlaceIdentity($0)) }
        self.friends = friends.map { ($0, PlainText.words($0.displayName) + [PlainText.folded($0.handle)]) }
        dishes = Self.dishes(in: items)

        // The same names come up again and again, so each is read once.
        var known: [String: [String]] = [:]
        func words(_ text: String?) -> [String] {
            guard let text, !text.isEmpty else { return [] }
            if let words = known[text] { return words }
            let words = PlainText.words(text)
            known[text] = words
            return words
        }
        // In the user's own language, and in English.
        var english = Calendar(identifier: .gregorian)
        english.locale = Locale(identifier: "en")
        let months = (0..<12).map { month in
            Set([calendar.monthSymbols, english.monthSymbols].flatMap { $0.indices.contains(month) ? words($0[month]) : [] })
        }
        var found: [String: [Int]] = [:]
        for (row, one) in shared.enumerated() {
            var all = Set(words(one.item.visit.note) + words(one.place) + words(one.area) + words(one.town) + words(one.item.author.displayName))
            all.insert(PlainText.folded(one.item.author.handle))
            let day = calendar.dateComponents([.year, .month], from: one.item.visit.visitedAt)
            if let month = day.month, months.indices.contains(month - 1) { all.formUnion(months[month - 1]) }
            if let year = day.year { all.insert(String(year)) }
            for word in all { found[word, default: []].append(row) }
        }
        entries = found.map { Entry(word: $0.key, stem: Dish.stem($0.key), rows: $0.value) }
    }

    /// `nil` when nothing was typed yet.
    public func find(_ typed: String) -> Found? {
        // A handle may be typed with its sign.
        let all = PlainText.words(typed.replacing("@", with: ""))
        guard !all.isEmpty else { return nil }
        let telling = all.filter { !Self.joining.contains($0) }
        let asked = telling.isEmpty ? all : telling
        var hits: Set<Int>?
        for word in asked {
            let stem = Dish.stem(word)
            var here: Set<Int> = []
            for entry in entries where entry.word.hasPrefix(word) || entry.stem == stem { here.formUnion(entry.rows) }
            hits = hits.map { $0.intersection(here) } ?? here
        }
        let rows = (hits ?? []).sorted()
        let key = Dish.key(typed), line = PlainText.line(typed)
        return Found(
            title: dishes.first { $0.id == key }.map { Self.capital($0.name) } ?? Self.capital(line),
            friends: friends.filter { friend in asked.allSatisfy { word in friend.words.contains { $0.hasPrefix(word) } } }.map(\.profile),
            items: rows.map { items[$0] }, placeCount: Set(rows.map { places[$0] }).count, personCount: Set(rows.map { items[$0].author.id }).count
        )
    }

    /// What friends had most, to offer before anything is typed.
    public func usual(limit: Int = 8) -> [Dish] {
        dishes.prefix(limit).map { Dish(id: $0.id, name: Self.capital($0.name), visitCount: $0.visitCount) }
    }

    /// Every dish named in a note, once for each visit, most often first.
    private static func dishes(in items: [FeedItem]) -> [Dish] {
        var all: [String: Dish] = [:], order: [String] = []
        for item in items {
            var named: Set<String> = []
            for part in Dish.parts(of: item.visit.note ?? "") {
                let key = Dish.key(part)
                guard !key.isEmpty, named.insert(key).inserted else { continue }
                // Newest first, so the first spelling met is the latest.
                if all[key] == nil {
                    all[key] = Dish(id: key, name: part, visitCount: 0)
                    order.append(key)
                }
                all[key]?.visitCount += 1
            }
        }
        return order.enumerated().sorted { (all[$1.element]?.visitCount ?? 0, $0.offset) < (all[$0.element]?.visitCount ?? 0, $1.offset) }
            .compactMap { all[$0.element] }
    }

    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static let joining: Set<String> = ["with", "at", "in", "on", "and", "the", "from", "of", "by"]
}

/// The friends list: whoever shared last comes first, and those who haven't
/// shared yet stand by themselves.
public struct FriendRoll: Hashable, Sendable {
    public struct Sharer: Identifiable, Hashable, Sendable {
        public var profile: SocialProfile
        /// Their newest visit.
        public var lastAt: Date

        public var id: SocialProfile.ID { profile.id }
    }

    public var sharing: [Sharer]
    /// In the order they came, which is by name.
    public var quiet: [SocialProfile]

    public init(friends: [SocialProfile], last: [SocialProfile.ID: Date]) {
        sharing = friends.enumerated()
            .compactMap { offset, friend in last[friend.id].map { (offset, Sharer(profile: friend, lastAt: $0)) } }
            .sorted { ($1.1.lastAt, $0.0) < ($0.1.lastAt, $1.0) }
            .map(\.1)
        quiet = friends.filter { last[$0.id] == nil }
    }
}
