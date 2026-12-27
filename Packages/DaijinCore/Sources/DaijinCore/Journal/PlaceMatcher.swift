import Foundation

/// A place a payment or a photo may belong to, with every name it goes by.
public struct PlaceCandidate: Identifiable, Hashable, Sendable {
    public var place: Place
    public var altNames: [String]
    /// One of several branches, so the shop's name alone never says which one.
    public var isChain: Bool

    public var id: Place.ID { place.id }

    public init(_ place: Place, altNames: [String] = [], isChain: Bool = false) {
        self.place = place
        self.altNames = altNames
        self.isChain = isChain
    }
}

/// The user's answers to "which place is this shop?", by `MerchantIdentity.key`.
/// A shop with branches has one answer for each branch the user has been to.
public struct RememberedShops: Hashable, Sendable, ExpressibleByDictionaryLiteral {
    private var answers: [String: [Place.ID]]

    public init(_ answers: [String: [Place.ID]] = [:]) {
        self.answers = answers.mapValues { places in
            var seen: Set<Place.ID> = []
            return places.filter { seen.insert($0).inserted }
        }.filter { !$0.value.isEmpty }
    }

    /// `["kaapi kiosk": place]`. A key written twice has two places.
    public init(dictionaryLiteral elements: (String, Place.ID)...) {
        self.init(Dictionary(elements.map { ($0.0, [$0.1]) }, uniquingKeysWith: +))
    }

    /// Every place the user gave for this shop, in the order they were given.
    public func places(for merchantKey: String) -> [Place.ID] {
        answers[merchantKey] ?? []
    }

    public var isEmpty: Bool { answers.isEmpty }
    public var merchantKeys: [String] { answers.keys.sorted() }
}

/// What `PlaceMatcher` makes of the evidence.
public enum PlaceMatch: Hashable, Sendable {
    /// Clear enough to take without asking.
    case winner(Place.ID)
    /// Up to three, best first. The user is asked once, and the answer is
    /// remembered for the shop.
    case choices([Place.ID])
    case none
}

/// Finds the place from where the user stood and what the bank called the shop.
///
/// A pure function: the same input gives the same answer, with no clock, no
/// network and nothing random. It would rather ask than guess.
public enum PlaceMatcher {
    /// A location and how many metres it may be off by.
    public struct Fix: Hashable, Sendable {
        public var coordinate: Coordinate
        public var accuracy: Double

        public init(coordinate: Coordinate, accuracy: Double) {
            self.coordinate = coordinate
            self.accuracy = accuracy
        }

        /// Core Location reports a fix it couldn't make with an accuracy below
        /// zero. Such a fix, or one that isn't a number, says nothing about
        /// where the user is and is treated as no fix at all.
        public var isUsable: Bool {
            accuracy.isFinite && accuracy >= 0 && coordinate.latitude.isFinite && coordinate.longitude.isFinite
                && abs(coordinate.latitude) <= 90 && abs(coordinate.longitude) <= 180
        }

        /// Places this near can't be told apart by the fix: either may be where
        /// the user stands.
        var circle: Double { max(PlaceMatcher.sharpestCircle, 1.5 * accuracy) }

        /// A remembered answer holds this near the place it was about.
        var answerReach: Double { max(150, 2 * accuracy) }

        /// Beyond this a place isn't where the user is, whatever it is called.
        var farthest: Double { max(300, 5 * accuracy) }
    }

    /// At least this sure before a place is taken without asking.
    static let sureEnough = 0.6
    /// And this far ahead of the next best.
    static let clearLead = 0.2
    /// Below this a place isn't worth offering.
    static let worthOffering = 0.15
    /// However sharp a fix claims to be, places within this many metres of it
    /// are next door to each other.
    static let sharpestCircle = 20.0
    /// A name this like a place's is that place's name: every word the bank
    /// printed is in it, and they are most of it.
    static let strongName = 0.85

    /// - Parameters:
    ///   - fix: Where the shutter was pressed, or what Shortcuts handed over at the tap.
    ///   - shopName: As a bank prints it: often cut to 11 characters, or the
    ///     name of the company behind the shop.
    ///   - remembered: The user's earlier answers, by `MerchantIdentity.key`.
    ///     With a fix, an answer holds only near the place it was about. Without
    ///     one, only when it is the shop's single answer and nothing says the
    ///     shop has other branches. A payment gateway is never remembered.
    public static func match(
        fix: Fix?, shopName: String?, candidates: [PlaceCandidate], remembered: RememberedShops = [:]
    ) -> PlaceMatch {
        let fix = fix.flatMap { $0.isUsable ? $0 : nil }
        // Shut for good: nobody is there now. It can still be picked by hand.
        let shut = Set(candidates.filter(\.place.isClosed).map(\.id)), candidates = candidates.filter { !shut.contains($0.id) }
        if let shopName, let answer = rememberedPlace(for: shopName, fix: fix, candidates: candidates, remembered: remembered),
           !shut.contains(answer) {
            return .winner(answer)
        }

        let inReach = candidates.compactMap { candidate -> Evidence? in
            let distance = fix.map { candidate.place.coordinate.distance(to: $0.coordinate) }
            // With a fix, a place far from it isn't where the user is, whatever it is called.
            if let fix, let distance, distance > fix.farthest { return nil }
            return Evidence(candidate: candidate, distance: distance, likeness: shopName.map { nameLikeness($0, to: candidate) } ?? 0)
        }
        let namesOne = inReach.contains { $0.likeness >= fits }
        let ranked = inReach.compactMap { evidence -> Scored? in
            let score = score(
                distance: evidence.distance, accuracy: fix?.accuracy, likeness: evidence.likeness, namesAnother: namesOne,
                isKindNamed: shopName.map { categories(hintedBy: $0).contains(evidence.candidate.place.category) } ?? false
            )
            return score >= worthOffering ? Scored(id: evidence.candidate.id, score: score, distance: evidence.distance ?? 0) : nil
        }
        .sorted { ($1.score, $0.distance, $0.id.rawValue) < ($0.score, $1.distance, $1.id.rawValue) }

        guard let best = ranked.first else { return .none }
        let next = ranked.dropFirst().first?.score ?? 0
        // A chain's name fits every branch, listed here or not. Only a fix says which.
        let isOneOfMany = fix == nil && inReach.contains { $0.candidate.id == best.id && $0.candidate.isChain }
        if best.score >= sureEnough, best.score - next >= clearLead, !isOneOfMany, !isCrowded(around: best.id, fix: fix, inReach) {
            return .winner(best.id)
        }
        return .choices(ranked.prefix(3).map(\.id))
    }

    /// The place a shop was said to be, where that answer can be trusted here.
    private static func rememberedPlace(
        for shopName: String, fix: Fix?, candidates: [PlaceCandidate], remembered: RememberedShops
    ) -> Place.ID? {
        let shop = MerchantIdentity(name: shopName)
        guard shop.canBeRemembered else { return nil }
        let answers = remembered.places(for: shop.key)
        if let fix {
            // A chain has many branches. An answer holds only near the one it was about.
            let near = answers.filter { answer in
                candidates.first { $0.id == answer }.map { $0.place.coordinate.distance(to: fix.coordinate) <= fix.answerReach } ?? false
            }
            return near.count == 1 ? near[0] : nil
        }
        // Nothing says where the user is, so the name has to mean one place only.
        guard answers.count == 1, let answer = answers.first else { return nil }
        let isBranch = candidates.contains { candidate in
            candidate.id == answer ? candidate.isChain : nameLikeness(shopName, to: candidate) >= strongName
        }
        return isBranch ? nil : answer
    }

    /// Whether the fix leaves it open which of several places the user is at.
    /// Two places both inside its circle are told apart by the shop's name or
    /// by the user, never by which one is a few metres nearer.
    private static func isCrowded(around best: Place.ID, fix: Fix?, _ inReach: [Evidence]) -> Bool {
        guard let fix else { return false }
        let inside = inReach.filter { ($0.distance ?? .infinity) <= fix.circle }
        guard inside.count > 1, let mine = inside.first(where: { $0.candidate.id == best }) else { return false }
        let isNamed = mine.likeness >= fits && !inside.contains { $0.candidate.id != best && $0.likeness >= fits }
        return !isNamed
    }

    private struct Evidence {
        var candidate: PlaceCandidate
        var distance: Double?
        var likeness: Double
    }

    private struct Scored {
        var id: Place.ID
        var score: Double
        var distance: Double
    }

    // MARK: - Scoring

    /// A name at least this like a place's is taken to mean it.
    static let fits = 0.6

    /// Between 0 and 1. Closeness and name each count for themselves, so a
    /// company name that says nothing takes nothing away from standing at the door.
    ///
    /// - Parameters:
    ///   - namesAnother: The shop's name fits some place in reach. It then speaks
    ///     against every place it doesn't fit, which is what tells two doors apart.
    ///   - isKindNamed: "Brew" in the name and a brewery on the map agree.
    static func score(distance: Double?, accuracy: Double?, likeness: Double, namesAnother: Bool = false, isKindNamed: Bool = false) -> Double {
        let closeness = distance.map { self.closeness($0, accuracy: accuracy ?? 0) } ?? 0
        var score = 1 - (1 - 0.8 * closeness) * (1 - 0.85 * likeness)
        if namesAnother, likeness < fits / 2 { score *= 0.6 }
        return score > 0 && isKindNamed ? min(1, score + 0.05) : score
    }

    /// 1 at the door, a half at the distance a fix this rough can't tell apart,
    /// and falling away quickly beyond.
    static func closeness(_ distance: Double, accuracy: Double) -> Double {
        let reach = max(60, 1.5 * accuracy)
        return 1 / (1 + (distance / reach) * (distance / reach))
    }

    /// How well a bank's name for a shop fits a place, between 0 and 1.
    public static func nameLikeness(_ shopName: String, to candidate: PlaceCandidate) -> Double {
        let shop = words(shopName)
        guard !shop.isEmpty else { return 0 }
        return ([candidate.place.name] + candidate.altNames).map { likeness(shop, words($0)) }.max() ?? 0
    }

    /// The same cleaning a merchant's name gets, so "Pvt Ltd", order numbers,
    /// accents and gateway codes count for nothing here either.
    static func words(_ name: String) -> [String] {
        MerchantIdentity(name: name).key.split(separator: " ").map(String.init)
    }

    /// Words half the places in a city have in their name.
    static let common: Set<String> = [
        "the", "and", "cafe", "coffee", "restaurant", "restaurants", "kitchen", "bar", "bakery", "hotel", "house", "food", "foods", "co",
        "tiffin", "room", "corner", "centre", "center", "point", "stall", "shop", "store", "stores", "mess", "bhavan", "sweets",
    ]

    private static func weight(_ word: String) -> Double { common.contains(word) ? 0.3 : 1 }

    static func likeness(_ shop: [String], _ place: [String]) -> Double {
        guard !place.isEmpty else { return 0 }
        let placeWeight = place.reduce(0) { $0 + weight($1) }

        // Run together, as some banks print it: "SARAVANABHA".
        let joinedShop = shop.joined(), joinedPlace = place.joined()
        var best = 0.0
        if joinedShop.count >= 6, joinedPlace.hasPrefix(joinedShop) {
            best = 0.7 + 0.3 * Double(joinedShop.count) / Double(joinedPlace.count)
        }

        var used: Set<Int> = []
        var found = 0.0, asked = 0.0, foundTelling = false
        for (index, word) in shop.enumerated() {
            let free = place.indices.filter { !used.contains($0) }
            var match = free.first { place[$0] == word }
            // A bank cuts the name short, so its last word may be the start of one.
            if match == nil, index == shop.count - 1, word.count >= (shop.count > 1 ? 1 : 5) {
                match = free.first { place[$0].hasPrefix(word) }
            }
            guard let match else {
                asked += weight(word)
                continue
            }
            used.insert(match)
            found += weight(place[match])
            asked += weight(place[match])
            foundTelling = foundTelling || !common.contains(place[match])
        }
        // "Cafe" alone names no café.
        guard foundTelling, asked > 0 else { return best }
        // How much of what the bank printed is in the place's name, and how much
        // of the place's name the bank printed.
        return max(best, found / asked * (0.7 + 0.3 * found / placeWeight))
    }

    /// Words in a shop's name that say what kind of place it is.
    private static let telling: [String: PlaceCategory] = {
        let groups: [PlaceCategory: [String]] = [
            .cafe: ["cafe", "coffee", "kaapi", "chai", "tea", "roasters"],
            .restaurant: ["restaurant", "restaurants", "kitchen", "biryani", "biriyani", "dhaba", "bhavan", "mess", "tiffin", "pizza", "pizzeria", "burger", "burgers", "dosa"],
            .bakery: ["bakery", "bakers", "bakehouse", "cakes"],
            .dessert: ["sweets", "dessert", "desserts", "icecream", "gelato", "creamery"],
            .bar: ["bar", "pub", "taproom", "lounge", "restobar"],
            .brewery: ["brew", "brewery", "brewing", "brewpub", "brewhouse"],
        ]
        return Dictionary(groups.flatMap { category, words in words.map { ($0, category) } }, uniquingKeysWith: { first, _ in first })
    }()

    static func categories(hintedBy shopName: String) -> Set<PlaceCategory> {
        Set(words(shopName).compactMap { telling[$0] })
    }
}
