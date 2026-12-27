import Foundation
import GRDB

/// A place on the "want to go" list, and since when.
public struct WantedPlace: Identifiable, Hashable, Sendable {
    public var place: Place
    public var savedAt: Date

    public var id: Place.ID { place.id }
}

extension JournalStore {
    /// The "want to go" list with its dates, saved last first. None that has
    /// shut, or that the user has been to since.
    public func wantedPlaces() async throws -> [WantedPlace] {
        try await writer.read { db in
            let dates = Dictionary(try Self.wishes(db).map { ($0.placeID, $0.savedAt) }, uniquingKeysWith: { first, _ in first })
            return try Place.fetchAll(db)
                .compactMap { place in place.isClosed ? nil : dates[place.id].map { WantedPlace(place: place, savedAt: $0) } }
                .sorted { ($1.savedAt, $0.id.rawValue) < ($0.savedAt, $1.id.rawValue) }
        }
    }
}

/// The cat's choice among the places the user wants to go to. Each has the same
/// chance, and none comes twice until all have been shown.
public struct CatPicks: Sendable {
    private let seed: UInt64
    private var round: UInt64 = 0
    /// Of this round, in the order they came.
    private var shown: [Place.ID] = []

    public init(seed: UInt64) { self.seed = seed }

    /// - Parameter wanted: The list as it is now. It may have changed since the last pick.
    public mutating func next(from wanted: [Place.ID]) -> Place.ID? {
        var left = wanted.filter { !shown.contains($0) }
        if left.isEmpty {
            // All were shown, so they go round again, and not with the one on screen.
            left = wanted.count > 1 ? wanted.filter { $0 != shown.last } : wanted
            shown = []
            round += 1
        }
        let pick = left.min { (order($0), $0.rawValue) < (order($1), $1.rawValue) }
        if let pick { shown.append(pick) }
        return pick
    }

    /// A shuffle that depends on the seed and the round, and not on the order of the list.
    private func order(_ place: Place.ID) -> UInt64 {
        var hash = place.rawValue.utf8.reduce(14_695_981_039_346_656_037 ^ mix(seed &+ round)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        hash = mix(hash)
        return hash
    }

    /// Spreads every bit over all of them (SplitMix64's last step), so that
    /// names that look alike still land far apart.
    private func mix(_ value: UInt64) -> UInt64 {
        var value = value &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// Why this place, in a few words. Always something that is true of it.
public enum CatPickReason: Hashable, Sendable {
    /// Close to where the user asked the map to find them just now.
    case nearHere
    /// One of a friend's favourites.
    case loved(by: String)
    case goesBack(String)
    case hasBeen(String)
    /// Around places the user went to again and again. From visits only.
    case nearUsual
    case saved(Date)

    /// What a friend has to do with the place.
    public struct Friend: Hashable, Sendable {
        public var name: String
        public var visitCount: Int
        public var isFavourite: Bool

        public init(name: String, visitCount: Int, isFavourite: Bool = false) {
            self.name = name
            self.visitCount = visitCount
            self.isFavourite = isFavourite
        }
    }

    /// Ten minutes on foot, in metres.
    static let near: Double = 800
    /// So many visits around it, in half a year, are "often".
    static let often = 3
    static let recently: TimeInterval = 182 * 86_400

    /// - Parameters:
    ///   - here: Where the user is, only if they tapped locate since the app was opened.
    ///   - visits: The journal's, and `places` theirs. Where a photo was taken is never looked at.
    public static func best(
        for wanted: WantedPlace, here: Coordinate?, friends: [Friend], visits: [Visit], places: [Place], now: Date
    ) -> CatPickReason {
        let spot = wanted.place.coordinate
        if let here, here.distance(to: spot) <= near { return .nearHere }
        let friends = friends.sorted { ($1.visitCount, $0.name) < ($0.visitCount, $1.name) }
        if let fan = friends.first(where: \.isFavourite) { return .loved(by: fan.name) }
        if let regular = friends.first, regular.visitCount >= 2 { return .goesBack(regular.name) }
        let around = Set(places.filter { $0.id != wanted.id && $0.coordinate.distance(to: spot) <= near }.map(\.id))
        let count = visits.count { visit in
            !visit.isDeleted && visit.startedAt <= now && now.timeIntervalSince(visit.startedAt) <= recently && visit.placeID.map(around.contains) == true
        }
        if count >= often { return .nearUsual }
        if let guest = friends.first, guest.visitCount == 1 { return .hasBeen(guest.name) }
        return .saved(wanted.savedAt)
    }

    /// "Asha loves it", "Saved in March"
    public func words(now: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        switch self {
        case .nearHere: return "Near you"
        case .loved(let name): return "\(name) loves it"
        case .goesBack(let name): return "\(name) keeps going back"
        case .hasBeen(let name): return "\(name) has been"
        case .nearUsual: return "Near where you often are"
        case .saved(let date):
            if calendar.isDate(date, equalTo: now, toGranularity: .month) { return "Saved this month" }
            var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide)
            if !calendar.isDate(date, equalTo: now, toGranularity: .year) { format = format.year() }
            return "Saved in \(date.formatted(format))"
        }
    }
}
