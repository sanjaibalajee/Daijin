import MapKit
import SwiftUI

extension UIColor {
    /// Apple's muted map is still a blue and green one, most of all in the
    /// dark. A veil in the page's color under the labels takes most of the
    /// color out and leaves roads and names readable. Thin in the dark, or the
    /// roads and the sea would go with it.
    static let mapWash = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.06, blue: 0.09, alpha: 0.3)
            : UIColor(red: 1, green: 0.98, blue: 0.95, alpha: 0.3)
    }
}

/// The same veil for a small SwiftUI map. Wide enough that nobody pans out of it.
struct MapWash: MapContent {
    var centre: CLLocationCoordinate2D

    init(around centre: CLLocationCoordinate2D) { self.centre = centre }

    var body: some MapContent {
        MapCircle(center: centre, radius: 200_000)
            .foregroundStyle(Color(uiColor: .mapWash))
            .mapOverlayLevel(level: .aboveRoads)
    }
}
