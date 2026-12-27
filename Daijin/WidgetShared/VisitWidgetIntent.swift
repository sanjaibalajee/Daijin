import AppIntents
import DaijinCore

/// What one widget on the Home Screen is about, chosen under "Edit Widget".
/// Left alone, as every widget placed before there was a choice, it is the newest.
///
/// The app has this type too: it asks which friends widgets are about, to keep
/// their pictures ready.
nonisolated struct VisitWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "What it shows"
    static let description = IntentDescription("The newest, your memories or one friend.")
    static let isDiscoverable = false

    @Parameter(title: "Show") var subject: WidgetSubject?

    init() {}

    var choice: WidgetChoice { subject.flatMap { WidgetChoice(id: $0.id) } ?? .newest }
}

/// One of the choices, by the identifier of its `WidgetChoice`.
nonisolated struct WidgetSubject: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What it shows"
    static let defaultQuery = WidgetSubjectQuery()

    static let newest = WidgetSubject(.newest, name: "Newest")
    static let memories = WidgetSubject(.memories, name: "Memories")

    let id: String
    var name: String

    init(_ choice: WidgetChoice, name: String) {
        id = choice.id
        self.name = name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

/// Reads the friends from the one file the widget has. A muted friend and one
/// who is no friend any more aren't in it.
nonisolated struct WidgetSubjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetSubject] {
        let known = all()
        return identifiers.compactMap { id in
            if let subject = known.first(where: { $0.id == id }) { return subject }
            // Muted or signed out for now: the widget stays about them, and shows the cat.
            return WidgetChoice(id: id).map { WidgetSubject($0, name: "A friend") }
        }
    }

    func suggestedEntities() async throws -> [WidgetSubject] { all() }

    func defaultResult() async -> WidgetSubject? { .newest }

    private func all() -> [WidgetSubject] {
        let friends = WidgetShelf()?.read()?.friends ?? []
        return [.newest, .memories] + friends.map { WidgetSubject(.friend($0.id), name: $0.firstName) }
    }
}
