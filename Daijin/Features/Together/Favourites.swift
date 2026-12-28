import DaijinCore
import SwiftUI

/// Four places someone likes most: upright photos in a row with the name under
/// each. One opens on the map.
struct FavouritesStrip: View {
    var spots: [TogetherPlace]
    /// The photo of theirs to show for a place.
    var moment: (TogetherPlace) -> Moment?
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var spotShown: SharedSpot?

    var body: some View {
        // Always the width of four, so one photo doesn't fill the page.
        let columns = typeSize.isAccessibilitySize ? 2 : Favourite.most
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.small, alignment: .top), count: columns), spacing: Space.row) {
            ForEach(spots, id: \.place.id) { spot in
                let shared = SharedSpot(spot), facts = app.social.facts(shared)
                Button { if !app.showOnMap(shared) { spotShown = shared } } label: {
                    VStack(alignment: .leading, spacing: Space.half) {
                        PlaceFace(moment: moment(spot), facts: facts)
                        Text(facts.name).type(.sub).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([facts.name, facts.area].compactMap(\.self).joined(separator: ", "))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("favourite")
                .task { await app.social.lookUp(spot.applePlaceID) }
                .fades()
            }
        }
        .motion(Motion.move, value: spots.map(\.place.id))
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
    }
}

/// The user's own four on their account, or the way to choose them.
struct OwnFavourites: View {
    @Environment(AppModel.self) private var app
    @State private var moments: [SharedPlace.ID: Moment] = [:]
    @State private var page: TogetherRoute?

    var body: some View {
        let spots = app.social.favourites
        VStack(alignment: .leading, spacing: Space.small) {
            if spots.isEmpty {
                Button { page = .favourites } label: { ActionRow(symbol: "heart", title: "Choose four favourites") }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("favourites-edit")
            } else {
                HStack {
                    Text("Favourites").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Space.medium)
                    Button { page = .favourites } label: {
                        Text("Edit")
                            .foregroundStyle(Color.secondaryInk)
                            .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit favourites")
                    .accessibilityIdentifier("favourites-edit")
                }
                FavouritesStrip(spots: spots) { moments[$0.place.id] }.padding(.bottom, Space.medium)
            }
        }
        .togetherSheet($page)
        .task(id: PhotosKey(spots, app)) {
            for spot in spots {
                let own = await app.photos(of: spot).first(where: \.isOwn)?.moment
                guard !Task.isCancelled else { return }
                moments[spot.place.id] = own
            }
        }
    }
}

/// Choosing the four from where the user has been, the most visited first. The
/// chosen ones stand on top and are dragged into order.
struct FavouritesEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [TogetherPlace]?
    @State private var places: [OwnPlace]?
    @State private var wanted = ""
    @State private var isSaving = false
    @State private var picks = 0

    /// With more places than this it is quicker to type.
    private static let many = 12

    var body: some View {
        let chosen = chosen ?? []
        Page {
            ForEach(chosen, id: \.place.id) { spot in own(spot) }
                .onMove { from, to in
                    self.chosen?.move(fromOffsets: from, toOffset: to)
                    picks += 1
                }
            if !offered.isEmpty {
                GroupHeading("Your places")
                ForEach(offered, id: \.place.id) { own in
                    Button { add(own) } label: {
                        PlaceLine(symbol: own.place.category.symbol, name: own.place.name, detail: own.visitCount == 1 ? "1 visit" : "\(own.visitCount) visits")
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(chosen.count >= Favourite.most)
                    .opacity(chosen.count >= Favourite.most ? 0.4 : 1)
                    .accessibilityHint("Adds it to your favourites")
                    .accessibilityIdentifier("favourite-place")
                }
            }
        }
        // Brings the handles.
        .environment(\.editMode, .constant(.active))
        .motion(Motion.move, value: chosen.map(\.place.id))
        .overlay {
            if places?.isEmpty == true, chosen.isEmpty {
                CatNote("Go somewhere first, then pick what you liked", .dosa, width: 200).accessibilityIdentifier("favourites-empty")
            } else if !wanted.isEmpty, offered.isEmpty, chosen.isEmpty {
                CatNote("Nothing like that", .plate)
            }
        }
        .modifier(PlaceFilter(isOffered: (places?.count ?? 0) > Self.many, text: $wanted))
        .navigationTitle("Favourites")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(isSaving || self.chosen == nil || chosen == app.social.favourites)
                    .accessibilityIdentifier("favourites-save")
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: picks)
        .task {
            if self.chosen == nil { self.chosen = app.social.favourites }
            guard let journal = app.journal, let all = try? await journal.places(), let visits = try? await journal.visits() else {
                return app.problem = "Your places couldn’t be loaded. Unlock your iPhone and try again."
            }
            places = OwnPlace.favouriteOrder(OwnPlace.all(places: all, visits: visits, saved: []))
        }
    }

    private func own(_ spot: TogetherPlace) -> some View {
        let facts = app.social.facts(SharedSpot(spot))
        return HStack(spacing: 0) {
            PlaceLine(symbol: facts.category.symbol, name: facts.name, detail: facts.area)
            Button("Remove \(facts.name)", systemImage: "xmark") {
                picks += 1
                chosen?.removeAll { $0.place.id == spot.place.id }
            }
            .labelStyle(.iconOnly)
            .font(TextRole.stamp.font)
            .foregroundStyle(Color.secondaryInk)
            .frame(minWidth: Row.target, minHeight: Row.target)
            .contentShape(.rect)
            .buttonStyle(.plain)
            .accessibilityIdentifier("favourite-remove")
        }
        // Of its own, or the name would take the place of the one on the cross.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("favourite-chosen")
    }

    private var offered: [OwnPlace] {
        let query = wanted.trimmingCharacters(in: .whitespaces)
        return (places ?? []).filter { own in
            !(chosen ?? []).contains { $0.isSame(as: own.place) }
                && (query.isEmpty || [own.place.name, own.place.neighbourhood ?? ""].contains { $0.localizedStandardContains(query) })
        }
    }

    private func add(_ own: OwnPlace) {
        guard let count = chosen?.count, count < Favourite.most else { return }
        picks += 1
        chosen?.append(own.spot)
    }

    private func save() {
        guard let chosen else { return }
        isSaving = true
        Task {
            if await app.social.setFavourites(chosen) { dismiss() }
            isSaving = false
        }
    }
}

/// A field to find a place by its name, once there are many.
private struct PlaceFilter: ViewModifier {
    var isOffered: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isOffered { content.searchable(text: $text, prompt: "Your places") } else { content }
    }
}
