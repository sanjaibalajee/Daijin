import DaijinCore
import MapKit
import SwiftUI

/// A place on its way into the journal, before the user has looked it over.
struct PlaceDraft: Hashable {
    var name: String
    var coordinate: Coordinate
    var category = PlaceCategory.other
    /// It came from Apple's search. The name and the spot then stay on this iPhone.
    var isApple = false
    /// Apple's identifier for it. Some places have none.
    var appleID: String?

    static let nameLimit = PlaceReference.nameLimit

    /// A place the user added, to be changed.
    init(_ place: Place) {
        self.init(name: place.name, coordinate: place.coordinate, category: place.category)
    }

    init(name: String, coordinate: Coordinate, category: PlaceCategory = .other, isApple: Bool = false, appleID: String? = nil) {
        self.name = name
        self.coordinate = coordinate
        self.category = category
        self.isApple = isApple
        self.appleID = appleID
    }

    func place(category: PlaceCategory, neighbourhood: String?) -> Place {
        Place(
            // The same listing added twice is one place.
            id: appleID.map { Place.ID("apple.\($0)") } ?? .make(), name: name, coordinate: coordinate, neighbourhood: neighbourhood,
            category: category, origin: isApple ? .apple : .manual, appleID: appleID, createdAt: .now
        )
    }
}

/// Adds a place no list knows: its name, what kind it is, and its spot, set by
/// moving the map under a pin that stands still. The kind matters beyond its
/// symbol: only some kinds are shown to friends without being asked.
struct AddPlacePage: View {
    var draft: PlaceDraft
    var title: String
    var action: String
    /// Under the kind, for a place that can be removed again.
    var onRemove: (() -> Void)?
    var onAdd: (Place) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name: String
    @State private var category: PlaceCategory
    @State private var centre: Coordinate
    @State private var isMoving = false
    @State private var camera: MapCameraPosition
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isNaming: Bool

    init(
        draft: PlaceDraft, title: String = "New place", action: String = "Add place", onRemove: (() -> Void)? = nil,
        onAdd: @escaping (Place) -> Void
    ) {
        self.draft = draft
        self.title = title
        self.action = action
        self.onRemove = onRemove
        self.onAdd = onAdd
        _name = State(initialValue: ServerText.shortened(draft.name, to: PlaceDraft.nameLimit))
        _category = State(initialValue: draft.category)
        _centre = State(initialValue: draft.coordinate)
        _camera = State(initialValue: .region(MKCoordinateRegion(center: draft.coordinate.location, latitudinalMeters: 400, longitudinalMeters: 400)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                map
                VStack(alignment: .leading, spacing: 0) {
                    TextField(
                        "Name", text: $name, prompt: Text("Name").foregroundStyle(Color.secondaryInk),
                        // A large name needs more than one line.
                        axis: typeSize.isAccessibilitySize ? .vertical : .horizontal
                    )
                        .type(.title)
                        .focused($isNaming)
                        .submitLabel(.done)
                        .onSubmit { isNaming = false }
                        .onChange(of: name) { _, text in
                            if !ServerText.fits(text, PlaceDraft.nameLimit) { name = ServerText.shortened(text, to: PlaceDraft.nameLimit) }
                            // On several lines Return writes a new one, where it should finish.
                            if text.contains(where: \.isNewline) {
                                name = text.filter { !$0.isNewline }
                                isNaming = false
                            }
                        }
                        .frame(minHeight: Row.target)
                        .accessibilityIdentifier("add-name")
                    // Follows the pin, so the user can tell it landed in the right part of town.
                    Text(area ?? " ").type(.sub).accessibilityHidden(area == nil).accessibilityIdentifier("add-area")
                }
                VStack(alignment: .leading, spacing: 0) {
                    kind
                    if let onRemove {
                        Button(role: .destructive, action: onRemove) {
                            ActionRow(symbol: "trash", title: "Remove place").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("place-remove")
                    }
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .pageGround()
        .bottomAction {
            WideButton(action, action: add)
                .disabled(tidyName.isEmpty)
                .padding(.bottom, Space.small)
                .accessibilityIdentifier("add-place")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .sensoryFeedback(Haptic.selection, trigger: isMoving) { _, moving in !moving }
        .task { await app.loadAtlas() }
    }

    // MARK: - Where

    private var map: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) { MapWash(around: draft.coordinate.location) }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { context in
                let next = Coordinate(context.region.center)
                // The first report is the map settling, not a finger.
                if next.distance(to: centre) > 0.5 { isMoving = true }
                centre = next
            }
            .onMapCameraChange(frequency: .onEnd) { _ in isMoving = false }
            .frame(height: 280)
            .overlay { pin }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(area.map { "Map, the place is in \($0)" } ?? "Map")
            .accessibilityHint("Drag the map to move the place")
            .accessibilityIdentifier("add-map")
    }

    /// The map's own selected pin, with a dot on the exact spot. It lifts
    /// while the map moves under it, and comes down where the finger let go.
    private var pin: some View {
        Circle()
            .fill(.primary)
            .frame(width: 6, height: 6)
            .overlay(alignment: .bottom) {
                Image(systemName: category.symbol)
                    .font(.body)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color.ground, in: .circle)
                    .padding(3)
                    .background(Color.persimmon, in: .circle)
                    .shadow(color: .black.opacity(0.22), radius: isMoving ? 6 : 2, y: isMoving ? 4 : 1)
                    .dynamicTypeSize(.large)
                    .fixedSize()
                    .offset(y: isMoving ? -18 : -10)
            }
            .motion(Motion.quick, value: isMoving)
            .motion(Motion.quick, value: category)
            .allowsHitTesting(false)
    }

    /// The part of town the pin stands in, as the nearest place Daijin knows has it.
    private var neighbourhood: String? {
        app.catalogue.nearest(to: centre, within: 500, limit: 1).first?.neighbourhood
    }

    private var area: String? { neighbourhood ?? City.containing(centre)?.name ?? app.atlas.town(at: centre)?.name }

    // MARK: - What

    private var kind: some View {
        Menu {
            Picker("Kind", selection: $category) {
                ForEach(PlaceCategory.allCases, id: \.self) { Label(Self.word(for: $0), systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            FigureRow(name: "Kind", figure: Self.word(for: category), symbol: "chevron.up.chevron.down", icon: category.symbol)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("add-kind")
    }

    /// "Place" says nothing where a kind is asked for.
    private static func word(for category: PlaceCategory) -> String { category == .other ? "Other" : category.name }

    // MARK: - Doing

    private var tidyName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        var done = draft
        done.name = tidyName
        done.coordinate = centre
        onAdd(done.place(category: category, neighbourhood: neighbourhood))
    }
}
