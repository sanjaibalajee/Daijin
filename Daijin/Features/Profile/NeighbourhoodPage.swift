import DaijinCore
import SwiftUI

/// A part of a city, for a page to open.
struct AreaRef: Hashable, Identifiable {
    var city: City
    /// `nil` for the places in no known area.
    var name: String?

    var id: String { "\(city.rawValue).\(name ?? "")" }
}

/// One neighbourhood: the user's photos there, the places they have been to,
/// and the ones left to try, each one tap from "Want to go".
struct NeighbourhoodPage: View {
    var area: AreaRef
    /// In a sheet of its own, which then needs a way out.
    var isSheet = false
    /// Shows a place on the map, once whatever covers it has closed.
    var show: (Place.ID) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: Loaded?
    @State private var hasFailed = false
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    /// What one read of the journal found. Replaced as a whole.
    private struct Loaded: Equatable {
        var area: Neighbourhood?
        /// Newest first.
        var photos: [ViewedPhoto] = []
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                heading
                if let loaded {
                    grid(loaded.photos)
                    if let found = loaded.area {
                        ForEach(found.visited) { visited($0) }
                        left(found.left)
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .pageGround()
        .overlay {
            if let loaded, loaded.area == nil {
                CatNote("Nothing here any more", .emptyBox).accessibilityIdentifier("area-empty")
            }
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // The name is the heading.
        .toolbar(removing: .title)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("area-done")
                }
            }
        }
        .task(id: app.journalRevision) { await load() }
        .photoViewer($viewing, in: photos)
        .presentsProblems()
    }

    private var title: String { area.name ?? "Elsewhere" }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).type(.display).shrinksToFit(.display, lines: 2).accessibilityAddTraits(.isHeader)
            if let found = loaded?.area {
                Facts(["\(found.visitedCount) of \(found.knownCount) places", found.lastVisitAt.map { "last \($0.formatted(.dateTime.day().month(.abbreviated).year()))" }])
                    .type(.sub)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("area-heading")
        .padding(.bottom, Space.small)
    }

    @ViewBuilder
    private func grid(_ shown: [ViewedPhoto]) -> some View {
        if !shown.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
                ForEach(shown) { photo in
                    Button { viewing = PhotoViewing(photos: shown, first: photo.id) } label: {
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                    }
                    .buttonStyle(.plain)
                    .photoSource(photo.id, in: photos)
                    .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("area-photo")
                }
            }
            .padding(.vertical, Space.small)
        }
    }

    private func visited(_ spot: Neighbourhood.Spot) -> some View {
        Button { show(spot.id) } label: {
            PlaceLine(symbol: spot.place.category.symbol, name: spot.place.name, detail: Counted.visits(spot.visitCount), tint: spot.place.category.tint)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Shows the place on the map")
        .accessibilityIdentifier("area-visited")
    }

    @ViewBuilder
    private func left(_ spots: [Neighbourhood.Spot]) -> some View {
        if !spots.isEmpty {
            Text("Left to try")
                .fontWeight(.semibold)
                .padding(.bottom, Space.half)
                .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
                .accessibilityAddTraits(.isHeader)
            ForEach(spots) { LeftRow(spot: $0, show: show) }
        }
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            let records = try await journal.records()
            let found = try await journal.neighbourhoods(of: area.city, catalogue: app.catalogue, records: records).first { $0.name == area.name }
            var next = Loaded(area: found)
            let names = Dictionary((found?.visited ?? []).map { ($0.id, $0.place.name) }, uniquingKeysWith: { first, _ in first })
            // No amount: the area is about where, and the visit's own page has it.
            next.photos = records.visits.compactMap { visit in
                guard let moment = visit.moment, let id = visit.placeID, let name = names[id] else { return nil }
                return ViewedPhoto(id: visit.id, moment: moment, place: name, time: visit.shownStart, note: visit.note, area: area.name)
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // A place saved here stays where the finger left it.
            if let before = loaded?.area?.spots.map(\.id) {
                let order = Dictionary(uniqueKeysWithValues: before.enumerated().map { ($1, $0) })
                next.area?.spots.sort { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
            }
            loaded = next
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The neighbourhood", isBlank: loaded == nil)
        }
    }
}

/// A place left to try: its name, which opens the map, and a bookmark.
private struct LeftRow: View {
    var spot: Neighbourhood.Spot
    var show: (Place.ID) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Pressed here, before the journal has answered.
    @State private var pressed: Bool?

    var body: some View {
        let isSaved = pressed ?? spot.isSaved
        HStack(spacing: Space.small) {
            Button { show(spot.id) } label: { PlaceLine(symbol: spot.place.category.symbol, name: spot.place.name, tint: spot.place.category.tint) }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("area-left")
            Button { save(!isSaved) } label: {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The symbol ends at the page's edge, not its target.
            .padding(.trailing, -Space.row)
            .motion(Motion.quick, value: isSaved)
            .accessibilityLabel("Want to go, \(spot.place.name)")
            .accessibilityValue(isSaved ? "Saved" : "Not saved")
            .accessibilityIdentifier("area-save")
        }
        .sensoryFeedback(Haptic.selection, trigger: pressed) { _, now in now != nil }
        .onChange(of: spot.isSaved) { pressed = nil }
    }

    private func save(_ isSaved: Bool) {
        guard pressed == nil else { return }
        pressed = isSaved
        Task {
            if isSaved {
                // Kept from now on, so it was found now.
                var place = spot.place
                if place.createdAt == .distantPast { place.createdAt = app.clock }
                if await !app.wantToGo(place) { pressed = nil }
            } else {
                await app.noLongerWantToGo(spot.id)
                if app.problem != nil { pressed = nil }
            }
        }
    }
}
