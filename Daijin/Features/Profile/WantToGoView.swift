import DaijinCore
import SwiftUI

/// The places saved for later, last saved first. A place opens on the map,
/// and a swipe takes it off the list.
struct WantToGoView: View {
    /// Whose neighbourhoods an empty list offers. `nil` for a town without a list of places.
    var city: City?
    /// Closes the profile, before the map shows the place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var places: [Place]?
    @State private var hasFailed = false
    @State private var isSending = false

    var body: some View {
        Page {
            ForEach(places ?? []) { place in
                Button {
                    close()
                    app.showPlace(place.id)
                } label: {
                    PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood, tint: place.category.tint)
                }
                .buttonStyle(PressableStyle())
                .swipeActions {
                    Button("Remove", systemImage: "bookmark.slash") { remove(place) }.tint(Color.secondaryInk)
                }
                .contextMenu {
                    Button("Take off the list", systemImage: "bookmark.slash") { remove(place) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Take off the list") { remove(place) }
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("saved-place")
            }
        }
        .overlay {
            if places?.isEmpty == true {
                VStack(spacing: Space.medium) {
                    CatNote("Nothing saved yet", .pickPlaces, width: 220).accessibilityIdentifier("saved-empty")
                    if let city {
                        NavigationLink("Find places") { NeighbourhoodsView(city: city, close: close) }
                            .buttonStyle(.quietCapsule)
                            .accessibilityIdentifier("saved-find")
                    }
                }
            }
        }
        .bottomAction {
            if places?.isEmpty == false {
                WideButton("Let the cat pick") {
                    close()
                    app.tab = .map
                    app.wantsCatPick = true
                }
                .accessibilityHint("Shows one of them on the map")
                .accessibilityIdentifier("saved-cat")
            }
        }
        .toolbar {
            if places?.isEmpty == false {
                ToolbarItem(placement: .primaryAction) {
                    Button("Send as text", systemImage: "square.and.arrow.up") { isSending = true }.accessibilityIdentifier("saved-send")
                }
            }
        }
        .showsFailure($hasFailed, isBlank: places == nil) { await load() }
        .sheet(isPresented: $isSending) { SendWantedView() }
        .navigationTitle("Want to go")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.journalRevision) { await load() }
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let saved = try await journal.savedPlaces()
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            withAnimation(places == nil ? nil : Motion.gentle(Motion.move)) { places = saved }
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("Your saved places", isBlank: places == nil)
        }
    }

    private func remove(_ place: Place) {
        Task { await app.takeOffWantToGo(place) }
    }
}
