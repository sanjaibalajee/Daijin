import DaijinCore
import SwiftUI

/// Everywhere the user has been, as a journal of cities or of trips. The two
/// words at the top are the heading and the way from one to the other.
struct CitiesView: View {
    enum Showing: Hashable, CaseIterable {
        case cities, trips

        var name: String { self == .cities ? "Cities" : "Trips" }
    }

    /// Closes whatever covers the map, before it shows something.
    var close: () -> Void
    @State private var showing: Showing
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: Loaded?
    @State private var hasFailed = false
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    /// What one read of the journal found. Replaced as a whole.
    private struct Loaded: Equatable {
        /// Away from home by country, the newest first.
        var countries: [Country] = []
        var homes: [CityStripContent] = []
        var years: [Year] = []

        var isEmpty: Bool { countries.isEmpty && homes.isEmpty }
        /// A single country needs no name.
        var namesCountries: Bool { countries.count > 1 }
    }

    private struct Country: Identifiable, Equatable {
        var id: String
        var towns: [CityStripContent]
    }

    private struct Year: Identifiable, Equatable {
        var id: Int
        var title: String
        var trips: [TripSpreadContent]
    }

    init(showing: Showing = .cities, close: @escaping () -> Void = {}) {
        _showing = State(initialValue: showing)
        self.close = close
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let loaded, !loaded.isEmpty {
                    words
                    Group {
                        switch showing {
                        case .cities: cities(loaded)
                        case .trips: trips(loaded)
                        }
                    }
                    .fades()
                }
            }
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .pageGround()
        .overlay {
            if let loaded, loaded.isEmpty {
                CatNote("No cities yet", .trip, width: 220).accessibilityElement(children: .combine).accessibilityIdentifier("cities-empty")
            } else if let loaded, showing == .trips, loaded.years.isEmpty {
                CatNote("No trips yet", .noTrips, width: 220).accessibilityElement(children: .combine).accessibilityIdentifier("trips-empty")
            }
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .navigationTitle(showing.name)
        .navigationBarTitleDisplayMode(.inline)
        // The two words are the heading.
        .toolbar(removing: .title)
        .task(id: app.journalRevision) { await load() }
        .photoViewer($viewing, in: photos)
        .sensoryFeedback(Haptic.selection, trigger: showing)
    }

    /// "Cities  Trips": the one shown in ink, the other in gray.
    private var words: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
        return line {
            ForEach(Showing.allCases, id: \.self) { choice in
                let isOn = choice == showing
                Button { withAnimation(Motion.gentle(Motion.fade)) { showing = choice } } label: {
                    Text(choice.name)
                        .type(.display)
                        .foregroundStyle(isOn ? Color.primary : Color.secondaryInk.opacity(0.6))
                        .frame(minHeight: Row.target)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isHeader, .isSelected] : [])
                .accessibilityIdentifier(choice == .cities ? "travel-cities" : "travel-trips")
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.medium)
    }

    // MARK: - Cities

    @ViewBuilder
    private func cities(_ loaded: Loaded) -> some View {
        ForEach(loaded.countries) { country in
            if loaded.namesCountries { heading(TravelWords.country(country.id)) }
            strips(country.towns)
        }
        if !loaded.homes.isEmpty {
            // Only once there is somewhere else.
            if !loaded.countries.isEmpty { heading("Home") }
            strips(loaded.homes)
        }
    }

    private func strips(_ towns: [CityStripContent]) -> some View {
        ForEach(towns) { town in
            CityStrip(city: town, namespace: photos) { photo in
                viewing = PhotoViewing(photos: Array(town.photos.prefix(CityStrip<TownView>.most)), first: photo.id)
            } destination: {
                TownView(id: town.id, close: close)
            }
            .padding(.bottom, Space.extraLarge)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(Color.secondaryInk)
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.small)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Trips

    private func trips(_ loaded: Loaded) -> some View {
        ForEach(loaded.years) { year in
            if loaded.years.count > 1 { heading(year.title) }
            ForEach(Array(year.trips.enumerated()), id: \.element.id) { index, trip in
                NavigationLink { TripView(id: trip.id, close: close) } label: { TripSpread(trip: trip, isMirrored: !index.isMultiple(of: 2)) }
                    .buttonStyle(PressableStyle())
                    .accessibilityHint("Opens the trip")
                    .accessibilityIdentifier("trip")
                    .padding(.horizontal, Space.page)
                    .padding(.bottom, Space.extraLarge)
            }
        }
    }

    // MARK: - Reading

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let records = try await journal.records(), travels = try await app.travels(records: records)
            let photographed = travels.towns.flatMap { $0.stops.filter(\.hasPhoto).map { Visit.ID($0.id) } }
            let seen = Dictionary(try await journal.rows(of: photographed, records: records).viewed().map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
            let stories = try await journal.stories(of: travels.trips, records: records)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            func strip(_ page: TownPage) -> CityStripContent {
                CityStripContent(page, trips: travels.trips(to: page.id).count, photos: page.stops.compactMap { seen[$0.id] })
            }
            var next = Loaded(homes: travels.towns.filter(\.isHome).map(strip))
            for page in travels.away {
                if let index = next.countries.firstIndex(where: { $0.id == page.town.country }) {
                    next.countries[index].towns.append(strip(page))
                } else {
                    next.countries.append(Country(id: page.town.country, towns: [strip(page)]))
                }
            }
            for story in stories {
                let year = app.calendar.component(.year, from: story.trip.start)
                if next.years.last?.id != year {
                    next.years.append(Year(id: year, title: story.trip.start.formatted(.dateTime.year()), trips: []))
                }
                next.years[next.years.count - 1].trips.append(TripSpreadContent(story))
            }
            loaded = next
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("Your cities", isBlank: loaded == nil)
        }
    }
}
