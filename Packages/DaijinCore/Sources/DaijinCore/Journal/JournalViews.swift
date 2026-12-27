import Foundation

// What each screen reads from the journal. None of it holds money: a screen
// that shows an amount asks the ledger with the visit identifiers given here.

/// One place on the map.
public struct MapPin: Identifiable, Hashable, Sendable {
    public var place: Place
    public var visitCount: Int
    public var lastVisitAt: Date?
    /// The thumbnail of the newest photo taken there.
    public var thumbName: String?
    /// On the "want to go" list.
    public var isSaved: Bool
    /// Visited, but never photographed: drawn as a dot, not a photo.
    public var hasOnlyUnphotographedVisits: Bool

    public var id: Place.ID { place.id }
}

/// Everything the place sheet shows.
public struct PlacePage: Hashable, Sendable {
    public var place: Place
    public var isSaved: Bool
    /// Newest first.
    public var visits: [Visit]
    public var firstVisitAt: Date?
    /// What the user has most often had here, as short chips.
    public var usual: [String]
    public var stamps: [Stamp]

    /// For "spent here": `LedgerStore.visitSpending(for:)`.
    public var visitIDs: [Visit.ID] { visits.map(\.id) }
}

/// A visit with its place, if that is known yet.
public struct JournalRow: Identifiable, Hashable, Sendable {
    public var visit: Visit
    public var place: Place?

    public var id: Visit.ID { visit.id }

    public init(visit: Visit, place: Place?) {
        self.visit = visit
        self.place = place
    }
}

/// One day of the journal, newest visit first.
public struct JournalDay: Identifiable, Hashable, Sendable {
    public var date: Date
    public var rows: [JournalRow]

    public var id: Date { date }
}

/// "This week · 5 places", and the visits to ask the ledger about.
public struct WeekSummary: Hashable, Sendable {
    public var interval: DateInterval
    public var placeCount: Int
    /// Places visited for the first time ever this week.
    public var newPlaceCount: Int
    public var visitIDs: [Visit.ID]
}

/// A month looked back on. Counts and identifiers only.
public struct Recap: Hashable, Sendable {
    public struct TopPlace: Identifiable, Hashable, Sendable {
        public var place: Place
        public var visitCount: Int

        public var id: Place.ID { place.id }
    }

    public var interval: DateInterval
    public var visitCount: Int
    public var placeCount: Int
    /// Places visited for the first time ever this month.
    public var newPlaceCount: Int
    /// The three visited most, most first.
    public var topPlaces: [TopPlace]
    public var neighbourhoodCount: Int
    public var visitIDs: [Visit.ID]
}
