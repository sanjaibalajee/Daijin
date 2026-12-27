import DaijinCore
import SwiftUI

/// What is seldom done with a place, behind one button beside its name: sending
/// it to somebody, a picture of the newest visit, its name and spot, and that it
/// has shut.
struct PlaceMenu: View {
    var place: Place
    /// What the journal knows. `nil` for a place that isn't in it.
    var page: PlacePage?
    @Environment(AppModel.self) private var app
    /// Asks when the user was there. For a place that shut, which has no row of actions.
    var wasHere: () -> Void
    @State private var sharing: VisitRef?
    @State private var isEditing = false

    var body: some View {
        Menu {
            if known.isClosed {
                Button("I was here", systemImage: "checkmark.circle", action: wasHere).accessibilityIdentifier("place-was-here")
            }
            if let link {
                ShareLink(item: link, subject: Text(known.name), message: Text(known.name)) { Label("Share place", systemImage: "mappin.and.ellipse") }
                    .accessibilityIdentifier("place-send")
            }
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
        #if DEBUG
        .task {
            guard MapDebug.saysWasHere, !MapDebug.isWasHereSpent else { return }
            MapDebug.isWasHereSpent = true
            // Not while the place's own sheet is still coming up.
            try? await Task.sleep(for: .seconds(2))
            wasHere()
        }
        #endif
    }

    private var known: Place { page?.place ?? place }
    /// Where it is, for whoever has any map. Nothing of the visits goes along.
    private var link: URL? {
        var link = URLComponents(string: "https://maps.apple.com/")
        link?.queryItems = [
            URLQueryItem(name: "ll", value: "\(known.coordinate.latitude),\(known.coordinate.longitude)"), URLQueryItem(name: "q", value: known.name),
        ]
        return link?.url
    }
    private var photographed: Visit.ID? { page?.visits.first { $0.moment != nil }?.id }
    private var canEdit: Bool { page != nil && known.isAddedByUser }
    /// One of the journal's, or a starter place, which enters it by this.
    private var canClose: Bool { page != nil || place.origin.isSeed }
}

/// A round control beside a place's name.
struct PlaceHeaderCircle: View {
    var symbol: String
    /// Something is on, and says so in its color as well as by its symbol.
    var tint: Tint?

    var body: some View {
        Image(systemName: symbol)
            .type(.stamp)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(tint?.color ?? Color.primary)
            .swapsSymbol(symbol)
            .frame(width: 30, height: 30)
            // The system's own fill, which shows on the sheet's glass and on the page alike.
            .background(tint?.soft ?? Color(uiColor: .secondarySystemFill), in: .circle)
            .frame(width: Row.target, height: Row.target)
            .contentShape(.rect)
    }
}

private extension Place.Origin {
    var isSeed: Bool { if case .seed = self { true } else { false } }
}
