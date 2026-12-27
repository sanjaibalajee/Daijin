import AppIntents
import CoreSpotlight
import DaijinCore
import Foundation

// What Spotlight, Siri and Shortcuts see of the journal. Each is made from a
// `Findable` card, which has no field for an amount, a friend or who was there.

/// A place on the user's map.
nonisolated struct PlaceEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static let defaultQuery = PlaceQuery()

    let id: String
    var name: String
    var area: String?
    var dishes: [String]
    var thumb: URL?

    init(_ card: Findable.PlaceCard, thumb: URL?) {
        id = card.id.rawValue
        name = card.name
        area = card.area
        dishes = card.dishes
        self.thumb = thumb
    }

    private var detail: String { [area, dishes.first].compactMap(\.self).joined(separator: " · ") }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: thumb.map { .init(url: $0) } ?? .init(systemName: "mappin"))
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.title = name
        set.displayName = name
        set.contentDescription = detail
        set.keywords = dishes
        set.thumbnailURL = thumb
        return set
    }
}

/// One visit: the place, what was had and the day.
nonisolated struct VisitEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Visit"
    static let defaultQuery = VisitQuery()

    let id: String
    var place: String
    var area: String?
    var had: String
    var startedAt: Date
    var thumb: URL?

    init(_ card: Findable.VisitCard, thumb: URL?) {
        id = card.id.rawValue
        place = card.place
        area = card.area
        had = card.had
        startedAt = card.startedAt
        self.thumb = thumb
    }

    /// What was had, where it was written down.
    private var title: String { had.isEmpty ? place : had }

    private var detail: String {
        [had.isEmpty ? nil : place, area, startedAt.formatted(.dateTime.day().month(.abbreviated).year())].compactMap(\.self).joined(separator: " · ")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)", image: thumb.map { .init(url: $0) } ?? .init(systemName: "camera"))
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.title = title
        set.displayName = title
        set.contentDescription = detail
        set.contentCreationDate = startedAt
        set.thumbnailURL = thumb
        return set
    }
}

/// Something the user has had. Only for asking: a dish has no page of its own.
nonisolated struct DishEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Dish"
    static let defaultQuery = DishQuery()

    let id: String
    var name: String

    init(_ dish: Dish) {
        id = dish.id
        name = dish.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", image: .init(systemName: "fork.knife")) }
}

// MARK: - Finding them

nonisolated struct PlaceQuery: EntityStringQuery {
    @MainActor @Dependency var app: AppModel

    func entities(for identifiers: [String]) async throws -> [PlaceEntity] { try await places { identifiers.contains($0.id.rawValue) } }

    func entities(matching string: String) async throws -> [PlaceEntity] { try await places { $0.name.localizedStandardContains(string) } }

    /// The ones visited last. Siri knows the names of these by heart.
    func suggestedEntities() async throws -> [PlaceEntity] { Array(try await places { _ in true }.prefix(50)) }

    @MainActor
    private func places(_ isWanted: (Findable.PlaceCard) -> Bool) async throws -> [PlaceEntity] {
        await app.spotlight.cards().places.filter(isWanted).map { PlaceEntity($0, thumb: app.spotlight.thumb($0.thumbName)) }
    }
}

nonisolated struct VisitQuery: EntityStringQuery {
    @MainActor @Dependency var app: AppModel

    func entities(for identifiers: [String]) async throws -> [VisitEntity] { try await visits { identifiers.contains($0.id.rawValue) } }

    func entities(matching string: String) async throws -> [VisitEntity] {
        try await visits { $0.had.localizedStandardContains(string) || $0.place.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [VisitEntity] { Array(try await visits { _ in true }.prefix(20)) }

    @MainActor
    private func visits(_ isWanted: (Findable.VisitCard) -> Bool) async throws -> [VisitEntity] {
        await app.spotlight.cards().visits.filter(isWanted).map { VisitEntity($0, thumb: app.spotlight.thumb($0.thumbName)) }
    }
}

nonisolated struct DishQuery: EntityStringQuery {
    @MainActor @Dependency var app: AppModel

    func entities(for identifiers: [String]) async throws -> [DishEntity] { try await dishes { identifiers.contains($0.id) } }

    func entities(matching string: String) async throws -> [DishEntity] { try await dishes { $0.name.localizedStandardContains(string) } }

    func suggestedEntities() async throws -> [DishEntity] { Array(try await dishes { _ in true }.prefix(50)) }

    @MainActor
    private func dishes(_ isWanted: (Dish) -> Bool) async throws -> [DishEntity] {
        await app.spotlight.cards().dishes.filter(isWanted).map(DishEntity.init)
    }
}

// MARK: - Opening them

/// "Show Kaapi Kadai in Daijin", and a tap on a place in Spotlight.
struct OpenPlaceIntent: OpenIntent {
    static let title: LocalizedStringResource = "Show a place"
    static let description = IntentDescription("Shows one of your places on your map.")

    @Parameter(title: "Place") var target: PlaceEntity
    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.spotlight.open(.place(.init(target.id)))
        return .result()
    }
}

/// A tap on a visit in Spotlight.
struct OpenVisitIntent: OpenIntent {
    static let title: LocalizedStringResource = "Show a visit"
    static let description = IntentDescription("Opens one of your visits.")

    @Parameter(title: "Visit") var target: VisitEntity
    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.spotlight.open(.visit(.init(target.id)))
        return .result()
    }
}

/// "Find my filter coffee in Daijin".
struct FindDishIntent: AppIntent {
    static let title: LocalizedStringResource = "Find a dish"
    static let description = IntentDescription("Shows every visit where you had it.")
    static let openAppWhenRun = true

    @Parameter(title: "Dish") var dish: DishEntity
    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.spotlight.open(.dish(dish.name))
        return .result()
    }
}
