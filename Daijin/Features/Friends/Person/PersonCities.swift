import DaijinCore
import SwiftUI

extension PersonTown {
    /// Its row in Cities.
    var rowID: String { "town.\(id.rawValue)" }
}

/// Every town they have been to, the latest first and home last.
struct PersonCities: View {
    var content: PersonContent
    var photos: Namespace.ID
    @Binding var viewing: PhotoViewing?
    var open: (Town.ID) -> Void

    var body: some View {
        if content.countries.isEmpty {
            PersonNote(line: "No towns yet", art: .noTrips, identifier: "person-cities-empty")
        } else {
            ForEach(content.countries) { country in
                if let name = country.name {
                    Text(name)
                        .foregroundStyle(Color.secondaryInk)
                        .fontWeight(.semibold)
                        .frame(minHeight: Row.target)
                        .inPage()
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("person-country")
                }
                ForEach(country.towns, id: \.rowID) { town in
                    PersonCityStrip(town: town, photos: photos, viewing: $viewing) { open(town.id) }.padding(.bottom, Space.large)
                }
            }
        }
    }
}

/// A town: its name large, what there is to say, and its photos running off the edge.
struct PersonCityStrip: View {
    var town: PersonTown
    var photos: Namespace.ID
    @Binding var viewing: PhotoViewing?
    var open: () -> Void
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Button(action: open) {
                HStack(spacing: Space.medium) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(town.name).type(.display).shrinksToFit(.display, lines: 2)
                        Facts(town.facts).type(.sub)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                    TownStamp(town: town.id, width: 56)
                }
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([town.name] + town.facts).joined(separator: ", "))
            .accessibilityHint("Opens the town")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("person-town")
            .inPage()
            if !town.photos.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Space.small) {
                        ForEach(town.photos) { photo in
                            PersonThumb(photo: photo, photos: photos) { viewing = PhotoViewing(photos: town.photos, first: photo.id) }.frame(width: drawn)
                        }
                    }
                }
                .followsPhotoViewer(viewing)
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, Space.page, for: .scrollContent)
                .frame(height: drawn * 4 / 3)
            }
        }
    }

    /// Grows a little with the words, and never takes the whole width.
    private var drawn: CGFloat { min(max(width, 120), 180) }
}

/// A small photo that opens.
struct PersonThumb: View {
    var photo: ViewedPhoto
    var photos: Namespace.ID
    var open: () -> Void

    var body: some View {
        Button(action: open) { MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail) }
            .buttonStyle(.plain)
            .photoSource(photo.id, in: photos)
            .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
            .accessibilityHint("Opens the photo")
            .accessibilityIdentifier("person-photo")
    }
}

/// A town by itself: its places on the map, the photos, the places by visits, and the trips there.
struct PersonTownPage: View {
    var town: PersonTown
    var isMe: Bool
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @State private var showsAll = false
    @Namespace private var photos

    /// Three rows of photos. The rest would push the places far down.
    private static let few = 9

    /// Where the user has been too it is a ring.
    private var dots: [TravelDot] {
        town.places.compactMap { place in
            place.facts.coordinate.map { TravelDot(id: place.id.rawValue, name: place.facts.name, coordinate: $0, isRing: place.isKnown) }
        }
    }

    private func show(_ spot: SharedSpot) {
        if !app.showOnMap(spot) { spotShown = spot }
    }

    var body: some View {
        let all = town.photos, shown = showsAll || all.count <= Self.few ? all : Array(all.prefix(Self.few))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.medium) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(town.name).type(.display).shrinksToFit(.display, lines: 2)
                            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("person-town-name")
                        Facts(town.facts + (isMe || town.knownCount == 0 ? [] : ["you know \(town.knownCount)"])).type(.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TownStamp(town: town.id, width: 76)
                }
                .padding(.bottom, Space.medium)
                .inPage()
                if !dots.isEmpty {
                    TravelMapBand(map: TravelMap(dots: dots, spoken: "Map of \(town.name), \(Counted.places(town.places.count))")) { id in
                        if let place = town.places.first(where: { $0.id.rawValue == id }) { show(place.spot) }
                    }
                    .padding(.bottom, Space.large)
                }
                if !all.isEmpty {
                    TravelMosaic(photos: shown, namespace: photos) { viewing = PhotoViewing(photos: shown, first: $0.id) }.inPage()
                }
                if shown.count < all.count {
                    MoreButton("All \(all.count) photos") { showsAll = true }.inPage()
                }
                if !town.places.isEmpty { GroupHeading("Places").inPage() }
                ForEach(town.places) { place in
                    PersonPlaceRow(place: place, identifier: "person-place") { show(place.spot) }.inPage()
                }
                if !isMe { SaveTown(places: town.places).inPage() }
                if !town.trips.isEmpty { GroupHeading("Trips").inPage() }
                ForEach(town.trips) { trip in
                    NavigationLink { PersonTripPage(trip: trip, isMe: isMe) } label: { FigureRow(name: trip.trip.name, figure: trip.facts[1]) }
                        .buttonStyle(PressableStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("person-town-trip")
                        .inPage()
                }
            }
            .padding(.vertical, Space.small)
        }
        .followsPhotoViewer(viewing)
        .background(Color.ground)
        .navigationTitle(town.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
    }
}

/// Puts every place of a friend's town that is new to the user on "Want to go".
private struct SaveTown: View {
    var places: [PersonPlace]
    @Environment(AppModel.self) private var app
    /// `nil` until the journal has answered.
    @State private var left: [Place]?
    @State private var isSaving = false
    @State private var saves = 0

    private struct Key: Equatable {
        var journal: Int
        var friends: Int
        var answers: Int
    }

    var body: some View {
        ZStack {
            if let left, !left.isEmpty || saves > 0 {
                Button { save(left) } label: {
                    ActionRow(
                        symbol: left.isEmpty ? "bookmark.fill" : "bookmark",
                        title: left.isEmpty ? "All on your list" : left.count == 1 ? "Save the 1 new to you" : "Save the \(left.count) new to you"
                    )
                }
                .buttonStyle(PressableStyle())
                .disabled(isSaving || left.isEmpty)
                .accessibilityHint(left.isEmpty ? "" : "Puts them on Want to go")
                .accessibilityIdentifier("person-town-save")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .task(id: Key(journal: app.journalRevision, friends: app.social.revision, answers: app.social.appleAnswers.count)) {
            let saved = Set(((try? await app.journal?.savedPlaces()) ?? []).map(\.id))
            left = places.filter { !$0.isKnown }.compactMap { app.social.keepable($0.spot) }.filter { !saved.contains($0.id) }
        }
    }

    private func save(_ places: [Place]) {
        isSaving = true
        Task {
            for place in places { guard await app.wantToGo(place) else { break } }
            saves += 1
            isSaving = false
        }
    }
}

/// One of their places on a line. It opens on the map.
struct PersonPlaceRow: View {
    var place: PersonPlace
    var identifier: String
    var open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) { PlaceLine(symbol: place.facts.category.symbol, name: place.facts.name, detail: place.detail) }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Shows the place on the map")
            .accessibilityIdentifier(identifier)
            .task(id: place.spot.appleID) { await app.social.lookUp(place.spot.appleID) }
    }
}

/// "All 24", under the first few of something.
struct MoreButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(Color.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
    }
}
