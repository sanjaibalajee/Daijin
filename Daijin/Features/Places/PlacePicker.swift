import DaijinCore
import MapKit
import SwiftUI

/// The one search for places: over the map to look at one, and wherever a
/// photo, a visit or a payment needs one. The user's own places first, then
/// starter places by name, then what Apple suggests in this city, and last a
/// way to add a place that nobody lists.
struct PlacePicker: View {
    enum Purpose {
        /// To see a place on the map. One of Apple's opens as it is, and nothing is
        /// kept. A place nobody lists can be added, and is then under "Want to go".
        case look
        /// To say where something was. A place that is new to Daijin is looked over first.
        case choose
    }

    var title: String
    var purpose = Purpose.choose
    /// A shop's name as the bank wrote it. Only compared with names on this
    /// iPhone: it is never typed into the field, so Apple is never asked about it.
    var hint = ""
    /// Where Apple is asked. Left out, the city of the last visit.
    var city: City?
    /// The same for a town that is neither city.
    var town: Town?
    /// Whose places are listed. Left out, those of the ledger on screen.
    var kind: LedgerKind?
    /// Where a new place would be, such as where the photo was taken.
    var spot: Coordinate?
    /// Whether the keyboard is up from the start.
    var startsTyping = true
    /// The user's places, when the screen before has them: they are listed
    /// from the first frame, and read again after it.
    var known: [DaijinCore.MapPin]?
    /// Lets the cat choose from "Want to go". Only the map can show what it found.
    var onCatPick: (() -> Void)?
    var onPick: (Place) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isTyping: Bool
    @State private var own: [DaijinCore.MapPin]?
    @State private var hasLoaded = false
    @State private var searchCity: City
    /// Somewhere that is neither city, where Apple is asked instead.
    @State private var searchTown: Town?
    @State private var apple = AppleSearch()
    @State private var resolving: AppleSearch.Suggestion.ID?
    @State private var draft: PlaceDraft?

    init(
        title: String, purpose: Purpose = .choose, hint: String = "", city: City? = nil, town: Town? = nil, kind: LedgerKind? = nil, spot: Coordinate? = nil,
        startsTyping: Bool = true, known: [DaijinCore.MapPin]? = nil, onCatPick: (() -> Void)? = nil,
        onPick: @escaping (Place) -> Void
    ) {
        self.title = title
        self.purpose = purpose
        self.hint = hint
        self.city = city
        self.town = town
        self.kind = kind
        self.spot = spot
        self.startsTyping = startsTyping
        self.known = known
        self.onCatPick = onCatPick
        self.onPick = onPick
        // The field is in its place from the start, so nothing moves once the sheet stands.
        _isTyping = State(initialValue: startsTyping)
        _own = State(initialValue: known)
        _searchCity = State(initialValue: city ?? .chennai)
        _searchTown = State(initialValue: town)
    }

    var body: some View {
        NavigationStack {
            Page {
                if typed.isEmpty {
                    untouched
                } else {
                    group("Your places", matching)
                    starterGroup("Places", starters)
                    appleGroup
                    addRow
                }
            }
            .overlay {
                if isEmpty {
                    Text(!typed.isEmpty ? "No places found" : purpose == .look ? "No places yet" : "Type a name")
                        .foregroundStyle(Color.secondaryInk)
                        .accessibilityIdentifier("picker-empty")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("picker-close")
                }
            }
            .searchable(text: $text, isPresented: $isTyping, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cafés, restaurants, bars")
            .autocorrectionDisabled()
            .navigationDestination(item: $draft) { draft in
                AddPlacePage(draft: draft) { add($0) }
            }
            .task { await load() }
        }
        .presentationDetents([.large])
        .presentsProblems()
        .onChange(of: typed) { apple.suggest(typed, in: region) }
        #if DEBUG
        .onAppear { if !hasLoaded, purpose == .look { text = MapDebug.query } }
        #endif
    }

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }

    // MARK: - Before anything is typed

    @ViewBuilder
    private var untouched: some View {
        let all = own ?? []
        switch purpose {
        case .look:
            let wanted = all.filter { $0.visitCount == 0 }
            group("Want to go", wanted)
            if !wanted.isEmpty, let onCatPick {
                Button {
                    dismiss()
                    onCatPick()
                } label: {
                    PlaceLine(symbol: "pawprint", name: "Let the cat pick")
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows one of them on the map")
                .accessibilityIdentifier("picker-cat")
            }
            group("Visited", all.filter { $0.visitCount > 0 })
        case .choose:
            let likely = hinted, starters = hintedStarters
            if !likely.isEmpty || !starters.isEmpty {
                heading("Suggestions")
                rows(likely)
                starterRows(starters)
            }
            group("Your places", all.filter { pin in !likely.contains { $0.id == pin.id } })
        }
    }

    /// The user's places that go by the shop's name. A bank writes more than
    /// the sign over the door says, so one name may be inside the other.
    private var hinted: [DaijinCore.MapPin] { (own ?? []).filter { Self.isAlike($0.place.name, hint) } }

    private var hintedStarters: [SeedPlace] {
        guard !hint.isEmpty else { return [] }
        let known = Set((own ?? []).map(\.place.id))
        return app.catalogue.places.filter { !known.contains($0.placeID) && Self.isAlike($0.name, hint) }.prefix(8).map(\.self)
    }

    private static func isAlike(_ name: String, _ hint: String) -> Bool {
        // Three letters are inside half the names there are.
        guard hint.count >= 4, name.count >= 4 else { return false }
        return name.localizedStandardContains(hint) || hint.localizedStandardContains(name)
    }

    // MARK: - What is listed

    private var matching: [DaijinCore.MapPin] {
        (own ?? []).filter { $0.place.name.localizedStandardContains(typed) || ($0.place.neighbourhood ?? "").localizedStandardContains(typed) }
    }

    /// Starter places by name, this city's first, without the user's own.
    private var starters: [SeedPlace] {
        guard typed.count >= 2 else { return [] }
        let known = Set((own ?? []).map(\.place.id))
        return app.catalogue.places
            .filter { !known.contains($0.placeID) && $0.name.localizedStandardContains(typed) }
            .sorted { ($0.city == searchCity ? 0 : 1, $0.name) < ($1.city == searchCity ? 0 : 1, $1.name) }
            .prefix(30).map(\.self)
    }

    /// Apple's suggestions, without the places already listed above them.
    private var suggestions: [AppleSearch.Suggestion] {
        let listed = Set(matching.map { $0.place.name.lowercased() } + starters.map { $0.name.lowercased() })
        return apple.suggestions.filter { !listed.contains($0.title.lowercased()) }
    }

    /// Any name can be added, once there is enough of it to be one.
    private var canAdd: Bool { typed.count >= 2 }

    private var isEmpty: Bool {
        guard let own else { return false }
        if typed.isEmpty { return own.isEmpty && hintedStarters.isEmpty }
        return matching.isEmpty && starters.isEmpty && suggestions.isEmpty && !apple.isAsking && !canAdd
    }

    // MARK: - Rows

    @ViewBuilder
    private func group(_ title: String, _ pins: [DaijinCore.MapPin]) -> some View {
        if !pins.isEmpty {
            heading(title)
            rows(pins)
        }
    }

    private func rows(_ pins: [DaijinCore.MapPin]) -> some View {
        ForEach(pins) { pin in
            Button { pick(pin.place) } label: {
                PlaceLine(symbol: pin.visitCount == 0 ? "bookmark" : pin.place.category.symbol, name: pin.place.name, detail: pin.place.neighbourhood)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("picker-result")
        }
    }

    @ViewBuilder
    private func starterGroup(_ title: String, _ found: [SeedPlace]) -> some View {
        if !found.isEmpty {
            heading(title)
            starterRows(found)
        }
    }

    private func starterRows(_ found: [SeedPlace]) -> some View {
        // With a city to name, every area goes under its name, not only the long ones.
        let isStacked = found.contains { $0.city != searchCity }
        return ForEach(found) { seed in
            Button { pick(seed.place(now: .now)) } label: {
                PlaceLine(symbol: seed.category.symbol, name: seed.name, detail: area(of: seed), isStacked: isStacked)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("picker-result")
        }
    }

    @ViewBuilder
    private var appleGroup: some View {
        if !suggestions.isEmpty {
            heading("Apple Maps")
            ForEach(suggestions) { suggestion in
                Button { Task { await pick(suggestion) } } label: {
                    PlaceLine(symbol: "mappin", name: suggestion.title, detail: suggestion.subtitle, isBusy: resolving == suggestion.id)
                }
                .buttonStyle(PressableStyle())
                .disabled(resolving != nil)
                .accessibilityIdentifier("picker-suggestion")
            }
        }
    }

    /// A stall, a friend's kitchen, a café that opened last week.
    @ViewBuilder
    private var addRow: some View {
        if canAdd {
            Gap()
            Button { draft = PlaceDraft(name: typed, coordinate: ground) } label: {
                PlaceLine(symbol: "plus", name: "Add “\(typed)”")
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("picker-add")
        }
    }

    /// Where Apple looks: around the photo or in the town when that is away from
    /// both cities, else in the whole city.
    private var region: MKCoordinateRegion {
        if let spot, City.containing(spot) == nil { return MKCoordinateRegion(center: spot.location, latitudinalMeters: 30_000, longitudinalMeters: 30_000) }
        guard let searchTown else { return searchCity.searchRegion }
        // A town may be a whole island group. Beyond this Apple's answers are from anywhere.
        let side = min(max(searchTown.reach * 2, 20_000), 200_000)
        return MKCoordinateRegion(center: searchTown.centre.location, latitudinalMeters: side, longitudinalMeters: side)
    }

    /// Where a place without a spot starts: at the photo, else where the user
    /// is or was last, as long as that is in this city.
    private var ground: Coordinate {
        if let spot { return spot }
        if let searchTown {
            if let here = app.locator.lastKnown, here.distance(to: searchTown.centre) <= searchTown.reach { return here }
            return searchTown.centre
        }
        if let here = app.locator.lastKnown, City.containing(here) == searchCity { return here }
        return Coordinate(searchCity.heart)
    }

    /// "Mylapore", and "Jayanagar, Bengaluru" for a starter place in the other city.
    private func area(of seed: SeedPlace) -> String? {
        let words = [seed.neighbourhood, seed.city == searchCity ? nil : seed.city.name].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            // A heading brings its own room above: nothing else parts two groups.
            .padding(.bottom, Space.half)
            .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Doing

    private func load() async {
        // Back from the page that adds a place, everything is still there.
        guard !hasLoaded else { return }
        guard let journal = try? await app.openJournal().store(for: kind ?? app.ledger) else {
            app.problem = "Your places couldn’t be loaded. Unlock your iPhone and try again."
            return
        }
        let last = city == nil ? try? await journal.lastVisit(asOf: app.now) : nil
        searchCity = city ?? last?.place.city ?? app.chosenCity ?? .chennai
        // The last visit was on a trip, so this one is there too.
        if town == nil, let last, last.place.city == nil, City.containing(last.place.coordinate) == nil {
            await app.loadAtlas()
            searchTown = app.atlas.town(at: last.place.coordinate)
        } else if town == nil, city == nil, last == nil, app.chosenTownID != nil {
            await app.loadAtlas()
            searchTown = app.chosenTown
        }
        do {
            own = try await journal.mapPins()
        } catch {
            // What the screen before had stays listed.
            own = own ?? []
            app.problem = "Your places couldn’t be loaded. Unlock your iPhone and try again."
        }
        hasLoaded = true
        if !typed.isEmpty { apple.suggest(typed, in: region) }
        #if DEBUG
        // To look at the page that adds a place without typing: `-pickerAdd "Amma Kitchen"`.
        if let name = UserDefaults.standard.string(forKey: "pickerAdd") {
            draft = PlaceDraft(name: name, coordinate: ground, category: .restaurant)
        }
        #endif
    }

    private func pick(_ place: Place) {
        dismiss()
        onPick(place)
    }

    /// A new place, looked over. From the map there is no visit to hold it, so
    /// it is kept as somewhere to go.
    private func add(_ place: Place) {
        guard purpose == .look else { return pick(place) }
        Task { if await app.wantToGo(place) { pick(place) } }
    }

    /// Asks Apple where the suggestion is. To keep it, the user looks it over
    /// first: what is kept is what they agreed to, not Apple's listing.
    private func pick(_ suggestion: AppleSearch.Suggestion) async {
        resolving = suggestion.id
        defer { resolving = nil }
        guard let found = await apple.place(for: suggestion, in: region) else {
            app.problem = "This place couldn’t be found. Check your connection and try again."
            return
        }
        // One of the user's own, under a name they gave it.
        if let appleID = found.appleID, let known = own?.first(where: { $0.place.appleID == appleID }) { return pick(known.place) }
        switch purpose {
        // The kind and the area are asked for again each time it is shown.
        case .look: pick(found.place(category: .other, neighbourhood: nil))
        case .choose: draft = found
        }
    }
}

/// One line: what kind of place, its name, and where.
struct PlaceLine: View {
    var symbol: String
    var name: String
    var detail: String?
    var isBusy = false
    /// The area under the name even where both would fit on one line.
    var isStacked = false
    /// Less than a page's row where the line shares the screen with a photo.
    var height = Row.height
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Beside many lines of large text the icon stays with the first.
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.medium) {
            IconSlot(symbol)
            if typeSize.isAccessibilitySize {
                stacked(lines: nil)
            } else if isStacked {
                stacked(lines: 1)
            } else {
                // One line when the name and the area both fit; the area drops under the name when
                // they don't, so two outlets of the same chain can still be told apart.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
                        Text(name).lineLimit(1)
                        Spacer(minLength: 0)
                        trailing.fixedSize()
                    }
                    stacked(lines: 1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, height < Row.height ? Space.half : Space.small)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func stacked(lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).lineLimit(lines)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var trailing: some View {
        if isBusy {
            ProgressView()
        } else if let detail, !detail.isEmpty {
            Text(detail).type(.sub).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        }
    }
}
