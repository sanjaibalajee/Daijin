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

    var body: some View {
        let facts = app.social.facts(spot)
        let isSaved = app.social.own(spot) != nil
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
                            guard let place = app.social.place(for: spot) else { return }
                            Task { _ = await app.wantToGo(place) }
                        } label: {
                            Label("Want to go", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                                .contentTransition(.symbolEffect(.replace))
                                .motion(Motion.quick, value: isSaved)
                                .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                        }
                        .disabled(isSaved || !facts.isNamed)
                        .accessibilityValue(isSaved ? "Saved" : "Not saved")
                        .accessibilityIdentifier("spot-save")
                        Button { directions(to: coordinate, name: facts.name) } label: {
                            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond")
                                .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                        }
                    }
                    .buttonStyle(.quietCapsule)
                    .fontWeight(.medium)
                    .lineLimit(1)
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
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(480), .large])
        .presentationDragIndicator(.visible)
        // Solid: glass over a photo takes on its colors.
        .presentationBackground(Color.ground)
        .presentsProblems()
    }

    private func directions(to coordinate: Coordinate, name: String) {
        let item: MKMapItem
        if #available(iOS 26, *) {
            item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate.location))
        }
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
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
