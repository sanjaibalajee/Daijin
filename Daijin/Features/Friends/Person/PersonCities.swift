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

    var body: some View {
        let all = town.photos, shown = showsAll || all.count <= Self.few ? all : Array(all.prefix(Self.few))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.medium) {
                    PersonWayMap(spots: town.places.compactMap(\.facts.coordinate))
                    HStack(spacing: Space.medium) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(town.name).type(.display).shrinksToFit(.display, lines: 2)
                                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("person-town-name")
                            Facts(town.facts).type(.sub)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        TownStamp(town: town.id, width: 76)
                    }
                }
                .padding(.bottom, Space.medium)
                .inPage()
                if !all.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
                        ForEach(shown) { photo in
                            PersonThumb(photo: photo, photos: photos) { viewing = PhotoViewing(photos: shown, first: photo.id) }
                        }
                    }
                    .inPage()
                }
                if shown.count < all.count {
                    MoreButton("All \(all.count) photos") { showsAll = true }.inPage()
                }
                if !town.places.isEmpty { GroupHeading("Places").inPage() }
                ForEach(town.places) { place in
                    PersonPlaceRow(place: place, identifier: "person-place") { if !app.showOnMap(place.spot) { spotShown = place.spot } }.inPage()
                }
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
