import DaijinCore
import MapKit
import SwiftUI

/// The city, muted, with Apple's own places hidden. Pins, the place sheet and
/// capture come with the next steps; until then this shows the map and nothing
/// that pretends to be them.
struct MapView: View {
    @Environment(AppModel.self) private var model
    @State private var city = City.chennai
    @State private var position = MapCameraPosition.region(City.chennai.region)

    var body: some View {
        // The map runs under the status bar and the tab bar, but still knows
        // where they are, so the city sits in the clear part and Apple's
        // credit stays readable above the tabs.
        GeometryReader { screen in
            Map(position: $position)
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
                .mapControlVisibility(.hidden)
                .safeAreaPadding(screen.safeAreaInsets)
                .ignoresSafeArea()
        }
        .accessibilityLabel("Map of \(city.name)")
        .accessibilityIdentifier("map")
        .task { await showLastCity() }
    }

    /// Opens on the city of the last visit. Set once and without a flight, so
    /// the map never moves under a finger.
    private func showLastCity() async {
        guard let place = try? await model.journal?.lastVisit(asOf: model.now)?.place,
              let last = place.city ?? City.containing(place.coordinate), last != city
        else { return }
        city = last
        position = .region(last.region)
    }
}

extension City {
    /// The whole city at a glance: about 28 km from top to bottom.
    var region: MKCoordinateRegion {
        MKCoordinateRegion(center: centre.location, latitudinalMeters: 28_000, longitudinalMeters: 28_000)
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
