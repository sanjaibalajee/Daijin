import DaijinCore
import MapKit
import SwiftUI

/// The one search for places: over the map to look at one, and wherever a
/// photo, a visit or a payment needs one. The user's own places first, then
/// friends' and starter places, towns, what Apple suggests around here, and last
/// a way to add a place that nobody lists.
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
    /// What the map stands over: Apple is asked around there, and the nearest come first.
    var near: Coordinate?
    /// Places only friends have been to.
    var friends: [Place] = []
    /// What Apple has near the middle of the map, the nearest first. Only listed.
    var around: [Place] = []
    /// Takes the map to a town. Without it none is listed.
    var onTown: ((Town) -> Void)?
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
        startsTyping: Bool = true, known: [DaijinCore.MapPin]? = nil, near: Coordinate? = nil, friends: [Place] = [], around: [Place] = [],
        onTown: ((Town) -> Void)? = nil, onCatPick: (() -> Void)? = nil,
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
        self.near = near
        self.friends = friends
        self.around = around
        self.onTown = onTown
        self.onCatPick = onCatPick
        self.onPick = onPick
        // The field is in its place from the start, so nothing moves once the sheet stands.
        _isTyping = State(initialValue: startsTyping)
        _own = State(initialValue: known)
        _searchCity = State(initialValue: city ?? .chennai)
        _searchTown = State(initialValue: town)
    }

    var body: some View {
        // Looked up once for the whole page: each goes through every place there is.
        let found = typed.isEmpty ? Found() : look()
        NavigationStack {
            Page {
                if typed.isEmpty {
                    untouched
                } else {
                    group("Your places", found.own)
                    friendGroup(found.friends)
                    starterGroup("Places", found.starters)
                    townGroup(found.towns)
                    appleGroup(found.apple)
                    addRow
                }
            }
            .overlay {
                if isEmpty(found) {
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
            let wanted = all.filter(\.isSaved)
            group("Want to go", wanted)
            if !wanted.isEmpty, let onCatPick {
                Button {
                    dismiss()
                    onCatPick()
                } label: {
                    PlaceLine(symbol: "pawprint", name: "The cat’s pick", tint: .persimmon)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows one of them on the map")
                .accessibilityIdentifier("picker-cat")
            }
            group("Visited", all.filter { $0.visitCount > 0 && !$0.isSaved })
            let starters = nearby
            starterGroup(position == nil ? "Well known in \(searchCity.name)" : "Near you", starters)
            if starters.isEmpty, !unlisted.isEmpty {
                heading("Around here")
                ForEach(unlisted) { place in row(place, symbol: place.category.symbol, tint: place.category.tint) }
            }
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

    /// Where the user is, once iOS may say so.
    private var position: Coordinate? {
        guard app.locator.access == .allowed, let here = app.locator.lastKnown else { return nil }
        // Of no use for a map that stands somewhere else.
        return here.distance(to: near ?? searchTown?.centre ?? searchCity.centre) < 35_000 ? here : nil
    }

    /// From where near and far are told apart.
    private var origin: Coordinate { position ?? spot ?? near ?? searchTown?.centre ?? Coordinate(searchCity.heart) }

    /// What was found for the words typed.
    private struct Found {
        var own: [DaijinCore.MapPin] = []
        var friends: [Place] = []
        var starters: [SeedPlace] = []
        var towns: [Town] = []
        var apple: [AppleSearch.Suggestion] = []

        var isEmpty: Bool { own.isEmpty && friends.isEmpty && starters.isEmpty && towns.isEmpty && apple.isEmpty }
    }

    private func look() -> Found {
        var found = Found(own: matching, friends: matchingFriends, towns: towns)
        found.starters = starters(besides: found.friends)
        // Apple's suggestions, without the places already listed above them.
        let listed = Set((found.own.map(\.place.name) + found.starters.map(\.name) + found.friends.map(\.name)).map { $0.lowercased() })
        found.apple = apple.suggestions.filter { !listed.contains($0.title.lowercased()) }
        return found
    }

    /// Everything Daijin knows goes by its other names, its area and its kind too: "A2B", "ice cream".
    private var matching: [DaijinCore.MapPin] {
        let pins = Dictionary((own ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return PlaceSearch.places((own ?? []).map(\.place), matching: typed, near: origin, catalogue: app.catalogue, atlas: app.atlas).compactMap { pins[$0.id] }
    }

    private var ownIDs: Set<Place.ID> { Set((own ?? []).map(\.place.id)) }

    private var matchingFriends: [Place] {
        guard typed.count >= 2, !friends.isEmpty else { return [] }
        let known = ownIDs
        return PlaceSearch.places(friends.filter { !known.contains($0.id) }, matching: typed, near: origin, catalogue: app.catalogue, atlas: app.atlas)
    }

    /// Starter places without the user's own and those of friends.
    private func starters(besides friends: [Place]) -> [SeedPlace] {
        guard typed.count >= 2 else { return [] }
        let known = ownIDs.union(friends.map(\.id))
        return app.catalogue.search(typed, near: origin, limit: 40).filter { !known.contains($0.placeID) }.prefix(30).map(\.self)
    }

    private var towns: [Town] {
        guard onTown != nil, typed.count >= 3 else { return [] }
        return app.atlas.towns(in: "IN", matching: typed).prefix(3).map(\.self)
    }

    private static let suggested = 8

    /// Before anything is typed: starter places close to the user, or the best known of the city.
    private var nearby: [SeedPlace] {
        let known = ownIDs
        if let position {
            return app.catalogue.nearest(to: position, within: 3_000, limit: 40).filter { !known.contains($0.placeID) }.prefix(Self.suggested).map(\.self)
        }
        guard searchTown == nil else { return [] }
        return app.catalogue.places.filter { $0.city == searchCity && !$0.isChain && !known.contains($0.placeID) }
            .sorted { ($1.score, $0.name) < ($0.score, $1.name) }.prefix(Self.suggested).map(\.self)
    }

    /// The same where Daijin has no list.
    private var unlisted: [Place] {
        let known = ownIDs
        return around.filter { !known.contains($0.id) }.prefix(Self.suggested).map(\.self)
    }

    /// Any name can be added, once there is enough of it to be one.
    private var canAdd: Bool { typed.count >= 2 }

    private func isEmpty(_ found: Found) -> Bool {
        guard let own else { return false }
        if typed.isEmpty { return own.isEmpty && (purpose == .look ? nearby.isEmpty && unlisted.isEmpty : hintedStarters.isEmpty) }
        return found.isEmpty && !apple.isAsking && !canAdd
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
            row(pin.place, symbol: pin.isSaved ? "bookmark.fill" : pin.place.category.symbol, tint: pin.isSaved ? .sea : pin.place.category.tint)
        }
    }

    private func row(_ place: Place, symbol: String, tint: Tint) -> some View {
        Button { pick(place) } label: {
            PlaceLine(symbol: symbol, name: place.name, detail: detail(place.neighbourhood, at: place.coordinate), tint: tint)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("picker-result")
    }

    @ViewBuilder
    private func friendGroup(_ found: [Place]) -> some View {
        if !found.isEmpty {
            heading("Friends")
            ForEach(found) { row($0, symbol: "person.2", tint: .honey) }
        }
    }

    @ViewBuilder
    private func townGroup(_ found: [Town]) -> some View {
        if !found.isEmpty, let onTown {
            heading("Towns")
            ForEach(found) { town in
                Button {
                    dismiss()
                    onTown(town)
                } label: {
                    PlaceLine(symbol: "building.2", name: town.name, tint: .sea)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows it on the map")
                .accessibilityIdentifier("picker-town")
            }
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
                PlaceLine(
                    symbol: seed.category.symbol, name: seed.name, detail: detail(area(of: seed), at: seed.coordinate), isStacked: isStacked,
                    tint: seed.category.tint
                )
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("picker-result")
        }
    }

    @ViewBuilder
    private func appleGroup(_ suggestions: [AppleSearch.Suggestion]) -> some View {
        if !suggestions.isEmpty {
            heading("Apple Maps")
            ForEach(suggestions) { suggestion in
                Button { Task { await pick(suggestion) } } label: {
                    PlaceLine(symbol: "mappin", name: suggestion.title, detail: suggestion.subtitle, isBusy: resolving == suggestion.id, tint: .stone)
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
        if apple.didFail {
            Text("No connection: only saved places")
                .type(.sub)
                .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
                .accessibilityIdentifier("picker-offline")
        }
        if canAdd {
            Gap()
            Button { draft = PlaceDraft(name: typed, coordinate: ground) } label: {
                PlaceLine(symbol: "plus", name: "Add “\(typed)”", tint: .persimmon)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("picker-add")
        }
    }

    /// Where Apple looks: around the photo, in the town or under the map when that
    /// is away from both cities, else in the whole city.
    private var region: MKCoordinateRegion {
        if let away = spot ?? middleOfNowhere, City.containing(away) == nil {
            return MKCoordinateRegion(center: away.location, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        guard let searchTown else { return searchCity.searchRegion }
        // A town may be a whole island group. Beyond this Apple's answers are from anywhere.
        let side = min(max(searchTown.reach * 2, 20_000), 200_000)
        return MKCoordinateRegion(center: searchTown.centre.location, latitudinalMeters: side, longitudinalMeters: side)
    }

    /// The map stands outside the town that was named to go with it.
    private var middleOfNowhere: Coordinate? {
        near.flatMap { near in searchTown.map { $0.centre.distance(to: near) <= max($0.reach, 8_000) } == true ? nil : near }
    }

    /// Where a place without a spot starts: at the photo, else where the user
    /// is or was last, as long as that is around here, else under the map.
    private var ground: Coordinate {
        if let spot { return spot }
        if let near {
            if let here = app.locator.lastKnown, here.distance(to: near) < 15_000 { return here }
            return near
        }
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

    /// "Mylapore · 350 m", as far as each is known.
    private func detail(_ area: String?, at coordinate: Coordinate) -> String? {
        let words = [area, position.map { Self.far($0.distance(to: coordinate)) }].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    /// "350 m" and "2.4 km", as the iPhone's region counts.
    static func far(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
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
        // To find a place by its town too.
        await app.loadAtlas()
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
    /// The color of its kind, on a soft round behind the symbol.
    var tint: Tint?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Beside many lines of large text the icon stays with the first.
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.medium) {
            if let tint { IconSlot(symbol, tint: tint) } else { IconSlot(symbol) }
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
