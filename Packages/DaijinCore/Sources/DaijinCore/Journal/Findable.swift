import CryptoKit
import Foundation

/// What of the journal Spotlight and Siri may know, and nothing else.
///
/// A card has no field for an amount, a payment, a friend or who was there. A
/// visit that is "Only me" has no card, and neither has a place the user has
/// only been to that way. The sample never has any.
public enum Findable {
    public struct PlaceCard: Identifiable, Hashable, Codable, Sendable {
        public var id: Place.ID
        public var name: String
        public var area: String?
        /// What the user had there most often.
        public var dishes: [String]
        /// The newest photo that may be seen.
        public var thumbName: String?
    }

    public struct VisitCard: Identifiable, Hashable, Codable, Sendable {
        public var id: Visit.ID
        public var place: String
        public var area: String?
        /// Without anything in it that reads as a price.
        public var had: String
        public var startedAt: Date
        public var thumbName: String?
    }

    public struct Cards: Hashable, Sendable {
        /// Visited last, first; then places only saved.
        public var places: [PlaceCard] = []
        /// Newest first.
        public var visits: [VisitCard] = []
        /// Most often first.
        public var dishes: [Dish] = []

        public init() {}
    }

    public static func cards(visits: [Visit], places: [Place], saved: Set<Place.ID>, catalogue: SeedCatalogue) -> Cards {
        let live = visits.filter { !$0.isDeleted }.sorted { ($1.startedAt, $0.id.rawValue) < ($0.startedAt, $1.id.rawValue) }
        // A note is the user's own line, and some write the bill into it.
        let open = live.filter { $0.audience == .friends }.map { visit in
            var visit = visit
            visit.note = VisitPicture.withoutPrices(visit.note)
            return visit
        }
        let been = Set(live.compactMap(\.placeID))
        let byPlace = Dictionary(grouping: open.filter { $0.placeID != nil }) { $0.placeID! }
        let finder = AreaFinder(catalogue: catalogue, places: places)
        let areas = Dictionary(places.map { ($0.id, finder.area(of: $0) ?? $0.neighbourhood) }, uniquingKeysWith: { first, _ in first })
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var cards = Cards()
        cards.places = places
            .filter { byPlace[$0.id] != nil || saved.contains($0.id) && !been.contains($0.id) }
            .sorted {
                (byPlace[$1.id]?.first?.startedAt ?? .distantPast, $0.name, $0.id.rawValue) < (byPlace[$0.id]?.first?.startedAt ?? .distantPast, $1.name, $1.id.rawValue)
            }
            .map { place in
                let here = byPlace[place.id] ?? []
                return PlaceCard(
                    id: place.id, name: place.name, area: areas[place.id] ?? nil, dishes: JournalStore.usual(in: here),
                    thumbName: here.lazy.compactMap(\.moment?.thumbName).first
                )
            }
        cards.visits = open.compactMap { visit in
            guard let place = visit.placeID.flatMap({ byID[$0] }) else { return nil }
            return VisitCard(
                id: visit.id, place: place.name, area: areas[place.id] ?? nil, had: visit.note, startedAt: visit.startedAt, thumbName: visit.moment?.thumbName
            )
        }
        cards.dishes = JournalStore.dishes(in: open)
        return cards
    }

    // MARK: - What changed

    /// What was handed over last time, as fingerprints: no name and no dish is
    /// written down a second time for this.
    public struct Fingerprints: Hashable, Codable, Sendable {
        var places: [String: String] = [:]
        var visits: [String: String] = [:]

        public init() {}
        public var isEmpty: Bool { places.isEmpty && visits.isEmpty }
    }

    public struct Changes: Sendable {
        public var places: [PlaceCard]
        public var visits: [VisitCard]
        public var gonePlaces: [Place.ID]
        public var goneVisits: [Visit.ID]
        /// To keep before any of it is handed over: everything that may be out
        /// there if that is cut short, so it is handed over again or taken back.
        public var during: Fingerprints
        /// To keep once all of it was handed over.
        public var after: Fingerprints

        public var isEmpty: Bool { places.isEmpty && visits.isEmpty && gonePlaces.isEmpty && goneVisits.isEmpty }
    }

    /// Only the cards that are new, different or gone.
    public static func changes(to cards: Cards, since before: Fingerprints) throws -> Changes {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func print(_ card: some Encodable) throws -> String {
            Data(SHA256.hash(data: try encoder.encode(card)).prefix(12)).base64EncodedString()
        }
        var after = Fingerprints()
        for card in cards.places { after.places[card.id.rawValue] = try print(card) }
        for card in cards.visits { after.visits[card.id.rawValue] = try print(card) }
        // A blank is like no card, so whatever has one is different next time.
        func unsure(_ old: [String: String], _ new: [String: String]) -> [String: String] {
            Dictionary(uniqueKeysWithValues: Set(old.keys).union(new.keys).map { ($0, old[$0] == new[$0] ? new[$0] ?? "" : "") })
        }
        var during = Fingerprints()
        during.places = unsure(before.places, after.places)
        during.visits = unsure(before.visits, after.visits)
        return Changes(
            places: cards.places.filter { before.places[$0.id.rawValue] != after.places[$0.id.rawValue] },
            visits: cards.visits.filter { before.visits[$0.id.rawValue] != after.visits[$0.id.rawValue] },
            gonePlaces: before.places.keys.filter { after.places[$0] == nil }.sorted().map { Place.ID($0) },
            goneVisits: before.visits.keys.filter { after.visits[$0] == nil }.sorted().map { Visit.ID($0) },
            during: during, after: after
        )
    }
}

extension JournalStore {
    /// The user's own journal only. The sample is refused.
    public func findable(catalogue: SeedCatalogue = .empty) async throws -> Findable.Cards {
        guard kind == .personal else { throw JournalError.wrongJournalKind }
        return Findable.cards(
            visits: try await visits(), places: try await places(), saved: Set(try await savedPlaces().map(\.id)), catalogue: catalogue
        )
    }
}
