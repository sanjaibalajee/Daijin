import Foundation
import GRDB

/// The invented person's map: made-up cafés and restaurants at real
/// neighbourhoods, and the visits their eating-out payments in `DemoLedger`
/// stand behind. The same rows and identifiers every time; nothing is random.
enum DemoJournal {
    /// Fills an empty demo journal, and ties its visits to the demo ledger's
    /// payments. Each step is safe to repeat.
    static func seedIfEmpty(_ journal: JournalStore, ledger: LedgerStore, calendar: Calendar) async throws {
        guard journal.kind == .demo, ledger.kind == .demo else { throw JournalError.wrongJournalKind }
        // The demo ledger's own clock, so both files tell one story.
        let reference = try await ledger.currentDate()
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: reference)?.start ?? reference
        let timed = stays.map { (stay: $0, startedAt: startedAt($0, weekStart: weekStart, calendar: calendar)) }

        try await journal.writer.write { db in
            guard try Place.fetchCount(db) == 0 else { return }
            for spot in spots {
                let place = Place(
                    id: placeID(spot.key), name: spot.name, coordinate: Coordinate(latitude: spot.latitude, longitude: spot.longitude),
                    neighbourhood: spot.neighbourhood, category: spot.category, origin: .manual, createdAt: reference,
                    closedAt: spot.isClosed ? reference : nil
                )
                try place.insert(db)
                if spot.isSaved { try SavedPlace(placeID: place.id, savedAt: reference).insert(db) }
                // The answer the invented person gave when first asked.
                if timed.contains(where: { $0.stay.spot == spot.key && $0.stay.payment != nil }) {
                    try ShopPlace(merchantKey: MerchantIdentity(name: spot.name).key, placeID: place.id, answeredAt: reference).save(db)
                }
            }
            for (stay, startedAt) in timed {
                guard let spot = spots.first(where: { $0.key == stay.spot }) else { continue }
                try Visit(
                    id: visitID(stay.id), placeID: placeID(spot.key), startedAt: startedAt, note: stay.note,
                    origin: stay.photo == nil ? .payment : .photo, audience: Visit.defaultAudience(at: spot.category),
                    moment: stay.photo.map { name in
                        Moment(
                            fileName: "\(Moment.samplePrefix)\(name).jpg", thumbName: "\(Moment.samplePrefix)\(name).jpg",
                            pixelWidth: 1_536, pixelHeight: 2_048, byteCount: 0, sha256: "", takenAt: startedAt + 120,
                            coordinate: Coordinate(latitude: spot.latitude, longitude: spot.longitude), accuracy: 10
                        )
                    },
                    createdAt: startedAt
                ).insert(db)
                for (position, name) in stay.with.enumerated() {
                    let companion = Companion(id: .init("demo.companion.\(Companion.key(of: name))"), name: name, createdAt: reference)
                    if try !Companion.exists(db, key: companion.id) { try companion.insert(db) }
                    try VisitCompanion(visitID: visitID(stay.id), companionID: companion.id, position: position).insert(db)
                }
            }
        }

        // Each visit that lacks its payment is tied, one by one: when the journal
        // is first filled, when that was cut short after any of them, and when
        // the demo ledger was cleared and loaded by itself.
        let tied = Set(try await ledger.visitLinks().map(\.visitID))
        for stay in stays where !tied.contains(visitID(stay.id)) {
            guard let payment = stay.payment else { continue }
            do {
                try await ledger.linkVisit(visitID(stay.id), to: .init("demo.\(payment)"), now: reference)
            } catch LedgerError.entryNotFound {
                // Deleted while looking around the demo.
            }
        }
    }

    /// What every identifier in the sample starts with, and no other.
    static let prefix = "demo."
    static func placeID(_ key: String) -> Place.ID { .init("demo.place.\(key)") }
    static func visitID(_ id: String) -> Visit.ID { .init("demo.visit.\(id)") }

    /// A paid visit happens when its payment does, or a little before it where
    /// the photo came first and the bill after.
    private static func startedAt(_ stay: Stay, weekStart: Date, calendar: Calendar) -> Date {
        let paid = stay.payment.flatMap { id in DemoLedger.payments.first { $0.id == id } }
        let moment = DemoLedger.moment(
            day: paid?.day ?? stay.day, paid?.hour ?? stay.hour, paid?.minute ?? stay.minute, weekStart: weekStart, calendar: calendar
        )
        return moment - TimeInterval(stay.minutesBeforePaying * 60)
    }

    // MARK: - Shapes

    struct Spot: Sendable {
        var key: String
        var name: String
        var category: PlaceCategory
        var neighbourhood: String
        var latitude: Double
        var longitude: Double
        /// On the "want to go" list, and not been to yet.
        var isSaved = false
        /// Shut since, and remembered.
        var isClosed = false
    }

    struct Stay: Sendable {
        var id: String
        var spot: String
        /// The demo payment behind it, by its identifier in `DemoLedger`.
        var payment: String?
        /// Without a payment: days from the start of the demo's current week.
        var day = 0
        var hour = 12
        var minute = 0
        var minutesBeforePaying = 0
        var note = ""
        /// One of the sample pictures the app ships.
        var photo: String?
        /// Who was there too.
        var with: [String] = []
    }

    /// Ten in Chennai, three in Bengaluru, three in Goa and one in Pondicherry. The names are invented; the
    /// neighbourhoods are where such a place could be.
    static let spots: [Spot] = [
        .init(key: "kaapi", name: "Kaapi Kadai", category: .cafe, neighbourhood: "Mylapore", latitude: 13.0339, longitude: 80.2676),
        .init(key: "bakehouse", name: "Marina Bakehouse", category: .bakery, neighbourhood: "Besant Nagar", latitude: 13.0002, longitude: 80.2668),
        .init(key: "thinnai", name: "Thinnai Tiffin Room", category: .restaurant, neighbourhood: "T. Nagar", latitude: 13.0418, longitude: 80.2341),
        .init(key: "brew", name: "Adyar Brew Works", category: .brewery, neighbourhood: "Adyar", latitude: 13.0067, longitude: 80.2573, isClosed: true),
        .init(key: "neithal", name: "Neithal Seafood Kitchen", category: .restaurant, neighbourhood: "Thiruvanmiyur", latitude: 12.9830, longitude: 80.2594),
        .init(key: "poonga", name: "Poonga Café", category: .cafe, neighbourhood: "Nungambakkam", latitude: 13.0604, longitude: 80.2420),
        .init(key: "sakkarai", name: "Sakkarai Ice Cream", category: .dessert, neighbourhood: "Alwarpet", latitude: 13.0339, longitude: 80.2520),
        .init(key: "pizzeria", name: "Tower Park Pizzeria", category: .restaurant, neighbourhood: "Anna Nagar", latitude: 13.0850, longitude: 80.2101),
        .init(key: "biryani", name: "Mount Road Biryani Mahal", category: .restaurant, neighbourhood: "Royapettah", latitude: 13.0540, longitude: 80.2640),
        .init(key: "taproom", name: "Velachery Taproom", category: .bar, neighbourhood: "Velachery", latitude: 12.9756, longitude: 80.2207, isSaved: true),
        .init(key: "burger", name: "Indiranagar Burger Garage", category: .restaurant, neighbourhood: "Indiranagar", latitude: 12.9719, longitude: 77.6412),
        .init(key: "park-cafe", name: "Cubbon Park Café", category: .cafe, neighbourhood: "Cubbon Park", latitude: 12.9763, longitude: 77.5929),
        .init(key: "cake", name: "Koramangala Cake Studio", category: .bakery, neighbourhood: "Koramangala", latitude: 12.9352, longitude: 77.6245, isSaved: true),
        .init(key: "fontainhas", name: "Fontainhas Courtyard Café", category: .cafe, neighbourhood: "Fontainhas", latitude: 15.4960, longitude: 73.8316),
        .init(key: "shack", name: "Low Tide Fish Shack", category: .restaurant, neighbourhood: "Palolem", latitude: 15.0100, longitude: 74.0230),
        .init(key: "anjuna", name: "Anjuna Bread Loft", category: .bakery, neighbourhood: "Anjuna", latitude: 15.5736, longitude: 73.7407),
        .init(key: "creperie", name: "Rue Suffren Crêperie", category: .restaurant, neighbourhood: "White Town", latitude: 11.9322, longitude: 79.8345),
    ]

    /// Everything the invented person did: a year and a bit of it.
    static let stays: [Stay] = beforeTheLedger + sinceTheLedger

    /// Twenty-three visits from before they kept track of money, a trip to Goa and a weekend in Pondicherry among them, so a year has
    /// something to look back on. Each is a photo of the pictures the later visits
    /// use too, and only the weekend was paid for by card. The three oldest are always in the
    /// year before, or by January in the one before that.
    private static let beforeTheLedger: [Stay] = [
        .init(id: "early-pizzeria-1", spot: "pizzeria", day: -380, hour: 20, minute: 10, note: "Margherita", photo: "pizza", with: ["Karthik", "Divya"]),
        .init(id: "early-thinnai-1", spot: "thinnai", day: -372, hour: 9, minute: 15, note: "Masala dosa", photo: "masala-dosa", with: ["Amma"]),
        .init(id: "early-biryani-1", spot: "biryani", day: -364, hour: 13, minute: 30, note: "Mutton biryani", photo: "biryani"),
        .init(id: "early-thinnai-2", spot: "thinnai", day: -338, hour: 13, minute: 5, note: "Mini meals", photo: "thali", with: ["Amma", "Appa"]),
        .init(id: "early-park-cafe-1", spot: "park-cafe", day: -325, hour: 11, minute: 20, note: "Cappuccino", photo: "cappuccino", with: ["Divya"]),
        .init(id: "early-bakehouse-1", spot: "bakehouse", day: -309, hour: 16, minute: 45, note: "Croissant", photo: "croissant"),
        .init(id: "early-burger-1", spot: "burger", day: -296, hour: 20, minute: 0, note: "Smash burger", photo: "burger"),
        .init(id: "early-poonga-1", spot: "poonga", day: -281, hour: 17, minute: 10, note: "Banana cake", photo: "cake"),
        .init(id: "early-biryani-2", spot: "biryani", day: -262, hour: 14, minute: 0, note: "Chicken biryani", photo: "biryani", with: ["Karthik"]),
        .init(id: "early-neithal-1", spot: "neithal", day: -247, hour: 13, minute: 25, note: "Fish curry meals", photo: "thali", with: ["Amma", "Appa"]),
        .init(id: "early-goa-1", spot: "fontainhas", day: -243, hour: 10, minute: 30, note: "Cappuccino", photo: "cappuccino", with: ["Divya", "Karthik"]),
        .init(id: "early-goa-2", spot: "anjuna", day: -242, hour: 9, minute: 20, note: "Croissant", photo: "croissant", with: ["Divya"]),
        .init(id: "early-goa-3", spot: "shack", day: -241, hour: 13, minute: 15, note: "Prawn pasta", photo: "pasta", with: ["Divya", "Karthik"]),
        .init(id: "early-goa-4", spot: "fontainhas", day: -240, hour: 11, minute: 5, note: "Bebinca", photo: "cake"),
        .init(id: "early-thinnai-3", spot: "thinnai", day: -233, hour: 8, minute: 50, note: "Idli, filter coffee", photo: "idli"),
        .init(id: "early-bakehouse-2", spot: "bakehouse", day: -221, hour: 17, minute: 30, note: "Croissant, chai", photo: "chai"),
        .init(id: "early-park-cafe-2", spot: "park-cafe", day: -209, hour: 10, minute: 40, note: "Filter coffee", photo: "filter-coffee"),
        .init(id: "early-brew-1", spot: "brew", day: -197, hour: 20, minute: 35, note: "Wheat beer", photo: "craft-beer"),
        .init(id: "early-poonga-2", spot: "poonga", day: -190, hour: 19, minute: 45, note: "Pasta", photo: "pasta", with: ["Divya"]),
        .init(id: "early-pondy-1", spot: "creperie", payment: "pondy-1", minutesBeforePaying: 55, note: "Mushroom crêpe", photo: "pizza", with: ["Amma", "Appa"]),
        .init(id: "early-pondy-2", spot: "creperie", payment: "pondy-2", minutesBeforePaying: 45, note: "Croissant, coffee", photo: "croissant", with: ["Amma", "Appa"]),
        .init(id: "early-bakehouse-3", spot: "bakehouse", day: -156, hour: 16, minute: 20, note: "Croissant", photo: "croissant"),
        .init(id: "early-burger-2", spot: "burger", day: -148, hour: 20, minute: 25, note: "Smash burger, fries", photo: "burger", with: ["Karthik"]),
    ]

    /// Twenty-five visits over the months the demo ledger covers. Fourteen have
    /// a photo, one of those was never paid for by this person, and eleven are
    /// payments alone.
    private static let sinceTheLedger: [Stay] = [
        // The regular: seven mornings at one café.
        .init(id: "kaapi-1", spot: "kaapi", payment: "kaapi-1", note: "Filter coffee", photo: "filter-coffee"),
        .init(id: "kaapi-2", spot: "kaapi", payment: "kaapi-2", note: "Filter coffee, idli", photo: "idli"),
        .init(id: "kaapi-3", spot: "kaapi", payment: "kaapi-3", note: "Filter coffee"),
        .init(id: "kaapi-4", spot: "kaapi", payment: "kaapi-4", minutesBeforePaying: 25, note: "Masala dosa, filter coffee", photo: "masala-dosa", with: ["Amma"]),
        .init(id: "kaapi-5", spot: "kaapi", payment: "kaapi-5", note: "Filter coffee"),
        .init(id: "kaapi-6", spot: "kaapi", payment: "kaapi-6", note: "Filter coffee, vada"),
        // Paid in cash and typed in as "Tea stall".
        .init(id: "kaapi-7", spot: "kaapi", payment: "chai", note: "Chai", photo: "chai", with: ["Amma"]),

        .init(id: "bakehouse-1", spot: "bakehouse", payment: "bakehouse-1", note: "Croissant, cold coffee", photo: "croissant"),
        .init(id: "bakehouse-2", spot: "bakehouse", payment: "bakehouse-2", note: "Sourdough loaf"),

        .init(id: "thinnai-1", spot: "thinnai", payment: "thinnai-1", minutesBeforePaying: 35, note: "Mini meals", photo: "thali", with: ["Amma"]),
        .init(id: "thinnai-2", spot: "thinnai", payment: "thinnai-2", note: "Ghee roast"),
        .init(id: "thinnai-3", spot: "thinnai", payment: "thinnai-3", note: "Mini meals", with: ["Amma"]),

        .init(id: "brew-1", spot: "brew", payment: "brew-1", minutesBeforePaying: 80, note: "Wheat beer, fries", photo: "craft-beer", with: ["Karthik"]),
        .init(id: "brew-2", spot: "brew", payment: "brew-2", note: "Stout"),

        .init(id: "neithal-1", spot: "neithal", payment: "neithal-1", note: "Fish curry meals"),

        .init(id: "poonga-1", spot: "poonga", payment: "poonga-1", note: "Cappuccino and banana cake", photo: "cake"),
        // A friend paid.
        .init(id: "poonga-2", spot: "poonga", day: -12, hour: 17, minute: 0, note: "Pasta", photo: "pasta", with: ["Divya"]),

        .init(id: "sakkarai-1", spot: "sakkarai", payment: "sakkarai-1", note: "Two scoops", photo: "ice-cream", with: ["Amma", "Divya"]),

        .init(id: "pizzeria-1", spot: "pizzeria", payment: "pizzeria-1", minutesBeforePaying: 45, note: "Margherita", photo: "pizza", with: ["Karthik"]),
        .init(id: "pizzeria-2", spot: "pizzeria", payment: "pizzeria-2", note: "Farmhouse pizza"),

        .init(id: "biryani-1", spot: "biryani", payment: "biryani-1", minutesBeforePaying: 40, note: "Mutton biryani", photo: "biryani", with: ["Karthik"]),
        .init(id: "biryani-2", spot: "biryani", payment: "biryani-2", note: "Chicken biryani"),

        .init(id: "burger-1", spot: "burger", payment: "burger-1", minutesBeforePaying: 30, note: "Smash burger, fries", photo: "burger"),
        .init(id: "burger-2", spot: "burger", payment: "burger-2", note: "Cheeseburger"),

        .init(id: "park-cafe-1", spot: "park-cafe", payment: "park-cafe", note: "Cappuccino", photo: "cappuccino"),
    ]
}
