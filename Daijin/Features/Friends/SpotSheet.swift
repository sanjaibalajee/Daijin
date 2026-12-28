import DaijinCore
import MapKit
import SwiftUI

/// A friend's place that the user's own map doesn't have: where it is, and
/// "Want to go". Looking at it puts nothing in the journal.
struct SpotSheet: View {
    var spot: SharedSpot
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The journal's place for this spot while it is on the "Want to go" list.
    @State private var saved: Place.ID?
    @State private var saves = 0

    private struct SavedKey: Equatable {
        var journal: Int
        var friends: Int
    }

    var body: some View {
        let facts = app.social.facts(spot)
        let isSaved = saved != nil
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                HStack(alignment: .top, spacing: Space.small) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(facts.name)
                            .type(.display)
                            .shrinksToFit(.display)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("spot-name")
                        Facts([facts.area, facts.category == .other ? nil : facts.category.name]).type(.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    CloseCircle { dismiss() }
                }
                if let coordinate = facts.coordinate {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: Space.small))
                        : AnyLayout(HStackLayout(spacing: Space.small))
                    layout {
                        Button {
                            Task { await toggle() }
                        } label: {
                            Label("Want to go", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                                .swapsSymbol(isSaved)
                                .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                        }
                        .disabled(!isSaved && !facts.isNamed)
                        .accessibilityValue(isSaved ? "Saved" : "Not saved")
                        .accessibilityIdentifier("spot-save")
                        Button { MapDirections.open(coordinate, name: facts.name) } label: {
                            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond")
                                .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                        }
                    }
                    .buttonStyle(.quietCapsule)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    if facts.isNamed, let place = app.social.keepable(spot) { PlaceTogether(place: place) }
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate.location, latitudinalMeters: 900, longitudinalMeters: 900)), interactionModes: [.pan, .zoom]) {
                        Annotation(facts.name, coordinate: coordinate.location) {
                            Circle().fill(.primary).frame(width: 18, height: 18).overlay { Circle().strokeBorder(Color.ground, lineWidth: 3) }
                        }
                        MapWash(around: coordinate.location)
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
                    .frame(height: 260)
                    .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.large)
            .padding(.bottom, Space.page)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(530), .large])
        .presentationDragIndicator(.visible)
        // Solid: glass over a photo takes on its colors.
        .presentationBackground(Color.ground)
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .task(id: SavedKey(journal: app.journalRevision, friends: app.social.revision)) {
            let places = (try? await app.journal?.savedPlaces()) ?? []
            let known = app.social.keepable(spot)?.id
            saved = places.first { $0.id == known }?.id
        }
        .presentsProblems()
    }

    private func toggle() async {
        if let saved { return await app.noLongerWantToGo(saved) }
        if let place = app.social.keepable(spot), await app.wantToGo(place) { saves += 1 }
    }
}

/// Closes a sheet, as the one on a place of the map does.
struct CloseCircle: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .type(.stamp)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(Color.secondaryInk)
                .frame(width: 30, height: 30)
                .background(Color.surfaceRaised, in: .circle)
                .frame(width: Row.target, height: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.trailing, -Space.small)
        .padding(.top, -Space.half)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("sheet-close")
    }
}
