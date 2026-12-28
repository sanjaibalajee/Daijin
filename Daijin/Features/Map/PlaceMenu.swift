import DaijinCore
import SwiftUI

/// What is seldom done with a place, behind one button beside its name: a
/// visit without a photo, a picture of the newest one, its name and spot, and
/// that it has shut.
struct PlaceMenu: View {
    var place: Place
    /// What the journal knows. `nil` for a place that isn't in it.
    var page: PlacePage?
    @Environment(AppModel.self) private var app
    /// The place under its real name, for the first time it enters the journal.
    var named: () async -> Place?
    @State private var sharing: VisitRef?
    @State private var isEditing = false
    @State private var adding: WasHere?

    var body: some View {
        Menu {
            Button("I was here", systemImage: "checkmark.circle") { Task { await askWhen() } }
                .accessibilityIdentifier("place-was-here")
            if let photographed {
                Button("Share a picture", systemImage: "square.and.arrow.up") { sharing = VisitRef(id: photographed) }
                    .accessibilityIdentifier("place-share")
            }
            if canEdit {
                Button("Change place", systemImage: "pencil") { isEditing = true }.accessibilityIdentifier("place-edit")
            }
            if canClose {
                let isClosed = known.isClosed
                Button(isClosed ? "Open again" : "Closed for good", systemImage: isClosed ? "door.left.hand.open" : "door.left.hand.closed") {
                    Task { await app.setClosed(!isClosed, known) }
                }
                .accessibilityIdentifier("place-shut")
            }
        } label: {
            PlaceHeaderCircle(symbol: "ellipsis")
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel("More about this place")
        .accessibilityIdentifier("place-more")
        .shareVisitSheet($sharing)
        .sheet(isPresented: $isEditing) { EditPlaceSheet(place: known) }
        .sheet(item: $adding) { WasHereSheet(place: $0.place) }
        #if DEBUG
        .task {
            guard MapDebug.saysWasHere, !MapDebug.isWasHereSpent else { return }
            MapDebug.isWasHereSpent = true
            // Not while the place's own sheet is still coming up.
            try? await Task.sleep(for: .seconds(2))
            await askWhen()
        }
        #endif
    }

    /// The place `WasHereSheet` is about.
    private struct WasHere: Identifiable {
        var place: Place
        var id: Place.ID { place.id }
    }

    private func askWhen() async {
        if page != nil { return adding = WasHere(place: known) }
        if let place = await named() { adding = WasHere(place: place) }
    }

    private var known: Place { page?.place ?? place }
    private var photographed: Visit.ID? { page?.visits.first { $0.moment != nil }?.id }
    private var canEdit: Bool { page != nil && known.isAddedByUser }
    /// One of the journal's, or a starter place, which enters it by this.
    private var canClose: Bool { page != nil || place.origin.isSeed }
}

/// A round control beside a place's name.
struct PlaceHeaderCircle: View {
    var symbol: String

    var body: some View {
        Image(systemName: symbol)
            .type(.stamp)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.secondaryInk)
            .frame(width: 30, height: 30)
            .background(Color.surfaceRaised, in: .circle)
            .frame(width: Row.target, height: Row.target)
            .contentShape(.rect)
    }
}

private extension Place.Origin {
    var isSeed: Bool { if case .seed = self { true } else { false } }
}
