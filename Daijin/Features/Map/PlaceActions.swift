import DaijinCore
import MapKit
import SwiftUI

/// Something to do with a place from its sheet.
enum PlaceDeed {
    /// On the "want to go" list, or off it.
    case save
    case photo
    /// Been there, just now or on another day.
    case now, anotherDay
}

/// The three things to do at a place, side by side: a photo there, that you have
/// been, and the way. One above the other when the words are large.
struct PlaceActions: View {
    var place: Place
    var act: (PlaceDeed) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.small))
        row {
            Button { act(.photo) } label: { ActionTile(name: "Photo", symbol: "camera.fill", isMain: true) }
                .accessibilityHint("Opens the camera for this place")
                .accessibilityIdentifier("place-photograph")
            Menu {
                Button("Just now", systemImage: "clock") { act(.now) }.accessibilityIdentifier("place-now")
                Button("Another day…", systemImage: "calendar") { act(.anotherDay) }.accessibilityIdentifier("place-was-here")
            } label: {
                ActionTile(name: "Been here", symbol: "checkmark")
            }
            .menuOrder(.fixed)
            .accessibilityIdentifier("place-been")
            DirectionsButton(coordinate: place.coordinate, name: place.name) {
                ActionTile(name: "Directions", symbol: "arrow.triangle.turn.up.right.diamond")
            }
            .accessibilityIdentifier("place-directions")
        }
        .buttonStyle(ChipStyle())
    }

    /// What the row takes, for the sheet's lowest height.
    static func height(_ typeSize: DynamicTypeSize) -> CGFloat {
        let one = ActionTile.height(typeSize)
        return typeSize.isAccessibilitySize ? 3 * one + 2 * Space.small : one
    }
}

/// One of the three: its symbol over its word, or beside it when the words are large.
private struct ActionTile: View {
    var name: String
    var symbol: String
    var isMain = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let symbolHeight: CGFloat = 24

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: Space.small))
            : AnyLayout(VStackLayout(spacing: Space.half))
        layout {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(height: Self.symbolHeight)
                .accessibilityHidden(true)
            Text(name).font(typeSize.isAccessibilitySize ? .body : TextRole.stamp.font)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(isMain ? Color.onAccent : Color.primary)
        .padding(.horizontal, Space.small)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height(typeSize))
        .background(isMain ? Color.persimmon : Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect(cornerRadius: 18, style: .continuous))
    }

    static func height(_ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        func line(_ style: UIFont.TextStyle) -> CGFloat { ceil(UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight) }
        return typeSize.isAccessibilitySize ? max(Row.target, line(.body) + 14) : max(60, symbolHeight + Space.half + line(.footnote) + Space.medium)
    }
}

// MARK: - Doing it

extension View {
    /// Does what was asked for with a place. One of Apple's is looked over before
    /// it enters the journal: what is kept is what the user agreed to, and its
    /// kind decides who sees the visits there.
    ///
    /// - Parameters:
    ///   - page: What the journal knows. `nil` for a place that isn't in it.
    ///   - kind: What Apple says it is, to begin with.
    ///   - named: The place under its real name, before it is kept.
    ///   - kept: It entered the journal under another identifier.
    ///   - saved: It is on the list now.
    func does(
        _ deed: Binding<PlaceDeed?>, at place: Place, page: PlacePage?, kind: PlaceCategory?, named: @escaping () async -> Place?,
        kept: @escaping (Place) -> Void, saved: @escaping () -> Void
    ) -> some View {
        modifier(PlaceDeeds(deed: deed, place: place, page: page, kind: kind, named: named, kept: kept, saved: saved))
    }
}

private struct PlaceDeeds: ViewModifier {
    @Binding var deed: PlaceDeed?
    var place: Place
    var page: PlacePage?
    var kind: PlaceCategory?
    var named: () async -> Place?
    var kept: (Place) -> Void
    var saved: () -> Void
    @Environment(AppModel.self) private var app
    @State private var looking: LookOver?
    /// Looked over, and done once that page has gone.
    @State private var agreed: (deed: PlaceDeed, place: Place)?
    @State private var adding: Adding?

    private struct LookOver: Identifiable {
        let id = UUID()
        var draft: PlaceDraft
        var deed: PlaceDeed
    }

    private struct Adding: Identifiable {
        var place: Place
        var id: Place.ID { place.id }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: deed) { _, asked in
                guard let asked else { return }
                deed = nil
                Task { await start(asked) }
            }
            .sheet(item: $looking, onDismiss: carryOn) { one in
                NavigationStack {
                    AddPlacePage(draft: one.draft, title: "Is this right?", action: one.deed == .save ? "Want to go" : "Go on") { place in
                        agreed = (one.deed, place)
                        looking = nil
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { looking = nil }.accessibilityIdentifier("look-over-close")
                        }
                    }
                }
                .presentsProblems()
            }
            .sheet(item: $adding) { WasHereSheet(place: $0.place) }
    }

    private func start(_ deed: PlaceDeed) async {
        // The sheet may not have read it yet.
        var page = page
        if page == nil { page = try? await app.journal?.placePage(place.id) }
        if let page {
            if deed == .save, page.isSaved { return await app.takeOffWantToGo(page.place) }
            return await finish(deed, at: page.place)
        }
        guard let place = await named() else { return }
        guard place.origin == .apple else { return await finish(deed, at: place) }
        looking = LookOver(
            draft: PlaceDraft(name: place.name, coordinate: place.coordinate, category: kind ?? place.category, isApple: true, appleID: place.appleID), deed: deed
        )
    }

    private func carryOn() {
        guard let agreed else { return }
        self.agreed = nil
        Task {
            await finish(agreed.deed, at: agreed.place)
            // One without Apple's identifier gets one of its own only now.
            if agreed.deed != .photo, agreed.place.id != place.id { kept(agreed.place) }
        }
    }

    private func finish(_ deed: PlaceDeed, at place: Place) async {
        switch deed {
        case .save: if await app.wantToGo(place) { saved() }
        case .photo: app.capture.photograph(place)
        case .now: await app.wasHere(place, at: app.clock)
        case .anotherDay: adding = Adding(place: place)
        }
    }
}

extension CaptureModel {
    /// Opens the camera for a place the user is at, so nobody guesses which one it is.
    /// The camera can't come up over a sheet, so what covers the tabs goes first.
    func photograph(_ place: Place) {
        guard session == nil, let app else { return }
        let session = CaptureSession(model: self, app: app, kind: app.ledger, window: nil, place: place)
        guard let root = FrontScreen.covered else { return open(session, isAnimated: true) }
        root.dismiss(animated: true) { [weak self] in
            guard let self, self.session == nil else { return }
            open(session, isAnimated: true)
        }
    }
}
