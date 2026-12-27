import DaijinCore
import SwiftUI

/// One town the user has been to: its map, their photos, their places by how
/// often they went, the trips there, and the friends who have been.
struct TownView: View {
    var id: Town.ID
    /// Closes whatever covers the map, before it shows something.
    var close: () -> Void = {}
    @Environment(AppModel.self) private var app
    @State private var loaded: Loaded?
    @State private var hasFailed = false
    @State private var friends: [Traveller] = []
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    /// What one read of the journal found. Replaced as a whole.
    private struct Loaded: Equatable {
        /// `nil` when nothing of the user's is there any more.
        var page: TownPage?
        var photos: [ViewedPhoto] = []
        /// Most visited first.
        var places: [Seen] = []
        var trips: [TripSpreadContent] = []
    }

    private struct Seen: Identifiable, Equatable {
        var place: Place
        var visitCount: Int
        var id: Place.ID { place.id }
    }

    private struct Traveller: Identifiable, Equatable {
        var person: SocialProfile
        var placeCount: Int
        var id: SocialProfile.ID { person.id }
    }

    private struct FriendsKey: Equatable {
        var friends: Int
        var phase: SocialModel.Phase
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let loaded, let page = loaded.page {
                    heading(page)
                    map(loaded, page)
                    Group {
                        TravelMosaic(photos: loaded.photos, namespace: photos) { photo in
                            viewing = PhotoViewing(photos: loaded.photos, first: photo.id)
                        }
                        .padding(.top, Space.large)
                        .padding(.bottom, Space.medium)
                        ForEach(loaded.places) { place($0) }
                        // The city by its parts, where Daijin knows them.
                        if let city = page.town.city {
                            NavigationLink { NeighbourhoodsView(city: city, close: close) } label: {
                                FigureRow(name: "Neighbourhoods", figure: "", icon: "map")
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityIdentifier("town-areas")
                        }
                        trips(loaded.trips)
                        company
                    }
                    .padding(.horizontal, Space.page)
                }
            }
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        // In the ink of its stamp.
        .pageGround(StampArt(id).ink)
        .overlay {
            if let loaded, loaded.page == nil {
                CatNote("Nothing here any more", .emptyBox).accessibilityIdentifier("town-empty")
            }
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .navigationTitle(loaded?.page?.town.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // The name is the heading.
        .toolbar(removing: .title)
        .toolbar {
            if let town = loaded?.page?.town {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Show on the map", systemImage: "map") {
                        close()
                        app.showTown(town)
                    }
                    .accessibilityIdentifier("town-map")
                }
            }
        }
        .task(id: app.journalRevision) { await load() }
        .task(id: FriendsKey(friends: app.social.revision, phase: app.social.phase)) { await loadFriends() }
        .photoViewer($viewing, in: photos)
    }

    private func heading(_ page: TownPage) -> some View {
        HStack(spacing: Space.medium) {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.town.name).type(.display).shrinksToFit(.display, lines: 2)
                Facts([Counted.places(page.placeCount), Counted.visits(page.visitCount), "since \(TravelWords.month(page.firstAt))"]).type(.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            InkStamp(art: StampArt(page.id), width: 84)
        }
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.medium)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("town-heading")
    }

    private func map(_ loaded: Loaded, _ page: TownPage) -> some View {
        let names = Dictionary(loaded.places.map { ($0.id.rawValue, $0.place.name) }, uniquingKeysWith: { first, _ in first })
        return TravelMapBand(
            map: TravelMap(dots: TravelMap.dots(page.stops, names: names), spoken: "Map of \(page.town.name), \(Counted.places(page.placeCount))")
        ) { show(Place.ID($0)) }
    }

    private func place(_ seen: Seen) -> some View {
        Button { show(seen.id) } label: {
            HStack(spacing: Space.medium) {
                IconSlot(seen.place.category.symbol, tint: seen.place.category.tint)
                FigureRow(name: seen.place.name, figure: "\(seen.visitCount)")
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(seen.place.name), \(Counted.visits(seen.visitCount))")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the place on the map")
        .accessibilityIdentifier("town-place")
    }

    @ViewBuilder
    private func trips(_ trips: [TripSpreadContent]) -> some View {
        if !trips.isEmpty {
            GroupHeading(trips.count == 1 ? "Your trip" : "Your trips").padding(.bottom, Space.small)
            ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                NavigationLink { TripView(id: trip.id, close: close) } label: { TripSpread(trip: trip, isMirrored: !index.isMultiple(of: 2)) }
                    .buttonStyle(PressableStyle())
                    .accessibilityHint("Opens the trip")
                    .accessibilityIdentifier("trip")
                    .padding(.bottom, Space.large)
            }
        }
    }

    @ViewBuilder
    private var company: some View {
        if !friends.isEmpty {
            GroupHeading("Friends who have been")
            ForEach(friends) { friend in
                TravellerRow(person: friend.person, words: Counted.places(friend.placeCount)) {
                    close()
                    app.social.show(friend.person)
                }
            }
        }
    }

    // MARK: - Doing

    private func show(_ place: Place.ID) {
        // A visit without a place has a dot of its own and nothing to open.
        guard loaded?.places.contains(where: { $0.id == place }) == true else { return }
        close()
        app.showPlace(place)
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let records = try await journal.records(), travels = try await app.travels(records: records)
            var next = Loaded(page: travels.towns.first { $0.id == id })
            if let page = next.page {
                let rows = try await journal.rows(of: page.stops.map { Visit.ID($0.id) }, records: records)
                next.photos = rows.viewed()
                next.places = Dictionary(grouping: rows.compactMap(\.place), by: \.id).values.map { Seen(place: $0[0], visitCount: $0.count) }
                    .sorted { ($1.visitCount, $0.place.name) < ($0.visitCount, $1.place.name) }
                next.trips = try await journal.stories(of: travels.trips(to: id), records: records).map(TripSpreadContent.init)
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            loaded = next
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The town", isBlank: loaded == nil)
        }
    }

    private func loadFriends() async {
        let found = await app.friendsTravels().compactMap { friend in
            friend.travels.towns.first { $0.id == id }.map { Traveller(person: friend.person, placeCount: $0.placeCount) }
        }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.fade) { friends = found }
    }
}

/// Many photos with a rhythm: a spread of three, a row of three, the spread
/// turned around, and so on.
struct TravelMosaic: View {
    var photos: [ViewedPhoto]
    var namespace: Namespace.ID
    var onPhoto: (ViewedPhoto) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Space.small) {
            ForEach(Array(stride(from: 0, to: photos.count, by: 3)), id: \.self) { start in
                let shown = Array(photos[start..<min(start + 3, photos.count)]), row = start / 3
                if row.isMultiple(of: 2) || shown.count < 3 {
                    PhotoSpread(isMirrored: row % 4 == 2) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, photo in
                            cell(photo, radius: index == 0 || shown.count < 3 ? Radius.photo : Radius.thumbnail)
                        }
                    }
                } else {
                    HStack(spacing: Space.small) { ForEach(shown) { cell($0, radius: Radius.thumbnail) } }
                }
            }
        }
    }

    private func cell(_ photo: ViewedPhoto, radius: CGFloat) -> some View {
        TravelPhoto(photo: photo, radius: radius, namespace: namespace) { onPhoto(photo) }
    }
}
