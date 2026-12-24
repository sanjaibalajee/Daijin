import Foundation
@testable import DaijinCore

/// Made-up places for the journal's tests. Two of them are next door.
enum Spots {
    static let mylapore = Coordinate(latitude: 13.0339, longitude: 80.2676)

    static let kiosk = Place(
        id: .init("kiosk"), name: "Kaapi Kiosk", coordinate: mylapore, neighbourhood: "Mylapore", category: .cafe,
        origin: .manual, createdAt: Fixture.date(1)
    )
    /// Twelve metres east of the kiosk.
    static let tiffin = Place(
        id: .init("tiffin"), name: "Mango Tree Tiffin Room", coordinate: mylapore.moved(east: 12), neighbourhood: "Mylapore",
        category: .restaurant, origin: .manual, createdAt: Fixture.date(1)
    )
    static let brewery = Place(
        id: .init("brewery"), name: "Hop Yard Brewing", coordinate: Coordinate(latitude: 13.0067, longitude: 80.2573), neighbourhood: "Adyar",
        category: .brewery, origin: .manual, createdAt: Fixture.date(1)
    )
    static let garage = Place(
        id: .init("garage"), name: "Lakeside Burger Garage", coordinate: Coordinate(latitude: 12.9719, longitude: 77.6412),
        neighbourhood: "Indiranagar", category: .restaurant, origin: .manual, createdAt: Fixture.date(1)
    )

    static func photo(_ name: String = "p1", at date: Date = Fixture.date(15, 13), where coordinate: Coordinate? = nil) -> Moment {
        Moment(
            fileName: "\(name).heic", thumbName: "\(name).thumb.heic", pixelWidth: 1_536, pixelHeight: 2_048, byteCount: 412_000,
            sha256: String(repeating: "ab", count: 32), takenAt: date, lens: .back, coordinate: coordinate, accuracy: coordinate == nil ? nil : 12
        )
    }
}

extension Coordinate {
    /// A point this many metres away, near enough for a test.
    func moved(north: Double = 0, east: Double = 0) -> Coordinate {
        Coordinate(
            latitude: latitude + north / 111_195,
            longitude: longitude + east / (111_195 * cos(latitude * .pi / 180))
        )
    }
}

extension JournalStore {
    /// An in-memory journal with the four made-up places.
    static func fixture(kind: LedgerKind = .personal) async throws -> JournalStore {
        let store = try JournalStore.inMemory(kind: kind, now: Fixture.now)
        for place in [Spots.kiosk, Spots.tiffin, Spots.brewery, Spots.garage] { try await store.upsertPlace(place) }
        return store
    }
}

/// Words that would mean a price had found its way into the journal.
enum AmountWords {
    static let all = ["amount", "minor", "money", "rupee", "paise"]

    static func found(in names: some Sequence<String>) -> [String] {
        names.filter { name in all.contains { name.lowercased().contains($0) } }
    }

    /// Every key an encoded value uses, at any depth.
    static func keys(of value: some Encodable) throws -> Set<String> {
        func keys(in object: Any) -> Set<String> {
            if let dictionary = object as? [String: Any] {
                return dictionary.reduce(into: Set(dictionary.keys)) { $0.formUnion(keys(in: $1.value)) }
            }
            return (object as? [Any])?.reduce(into: Set<String>()) { $0.formUnion(keys(in: $1)) } ?? []
        }
        return keys(in: try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)))
    }
}
