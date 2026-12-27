import DaijinCore
import SwiftUI

/// The areas of a city: those the user has been to, with how much of each they
/// have seen, and the rest below. Nothing here asks for all of them.
struct NeighbourhoodsView: View {
    /// Closes the profile, before the map shows a place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var city: City
    @State private var loaded: Loaded?
    @State private var hasFailed = false

    private struct Loaded: Equatable {
        var city: City
        var areas: [Neighbourhood]
    }

    private struct LoadKey: Equatable {
        var city: City
        var revision: Int
    }

    init(city: City, close: @escaping () -> Void) {
        _city = State(initialValue: city)
        self.close = close
    }

    var body: some View {
        Page {
            cities
            if let loaded {
                let seen = loaded.areas.filter { $0.visitedCount > 0 }
                ForEach(seen) { area in
                    row(area) {
                        VStack(alignment: .leading, spacing: 0) {
                            FigureRow(name: area.title, figure: "\(area.visitedCount) of \(area.knownCount)")
                            ThinBar(share: Double(area.visitedCount) / Double(max(area.knownCount, 1)), tint: .leaf)
                        }
                        .padding(.bottom, Space.small)
                    }
                    .accessibilityLabel("\(area.title), \(area.visitedCount) of \(area.knownCount) places")
                }
                if !seen.isEmpty, seen.count < loaded.areas.count {
                    Text("Not yet")
                        .fontWeight(.semibold)
                        .padding(.bottom, Space.half)
                        .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(loaded.areas.filter { $0.visitedCount == 0 }) { area in
                    row(area) { FigureRow(name: area.title, figure: "\(area.knownCount)") }
                        .accessibilityLabel("\(area.title), \(area.knownCount == 1 ? "1 place" : "\(area.knownCount) places")")
                }
            }
        }
        .overlay {
            if loaded?.areas.isEmpty == true {
                CatNote("No places known here", .binoculars).accessibilityIdentifier("areas-empty")
            }
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .navigationTitle("Neighbourhoods")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: LoadKey(city: city, revision: app.journalRevision)) { await load() }
        .sensoryFeedback(Haptic.selection, trigger: city)
    }

    /// The city is the heading, and the way to the other one.
    private var cities: some View {
        Menu {
            Picker("City", selection: $city) {
                ForEach(City.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Text(city.name).type(.display).shrinksToFit(.display)
                Image(systemName: "chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
            }
            .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.bottom, Space.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("City, \(city.name)")
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityIdentifier("areas-city")
    }

    /// Without the list's arrow: beside a name with a bar under it, it stood level with neither.
    private func row(_ area: Neighbourhood, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink {
            NeighbourhoodPage(area: AreaRef(city: area.city, name: area.name)) { id in
                close()
                app.showPlace(id)
            }
        } label: {
            label()
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the neighbourhood")
        .accessibilityIdentifier(area.visitedCount > 0 ? "area-seen" : "area-new")
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            let areas = try await journal.neighbourhoods(of: city, catalogue: app.catalogue)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            loaded = Loaded(city: city, areas: areas)
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The neighbourhoods", isBlank: loaded == nil)
        }
    }
}

extension Neighbourhood {
    /// Places in no known area are still somewhere.
    var title: String { name ?? "Elsewhere" }
}

extension ThinBar {
    /// A share that isn't of money.
    init(share: Double, tint: Tint? = nil) {
        self.init(.inr(paise: Int64((min(1, max(0, share)) * 1_000).rounded())), of: .inr(paise: 1_000), tint: tint)
    }
}
