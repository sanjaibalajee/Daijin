import MapKit
import SwiftUI

extension UIColor {
    /// Apple's muted map is still a blue and green one, most of all in the
    /// dark. A veil in the page's color under the labels takes most of the
    /// color out and leaves roads and names readable. The dark one leans
    /// warm, against the navy, and the two come out as a plain dark gray.
    static let mapWash = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.075, blue: 0.035, alpha: 0.6)
            : UIColor(white: 1, alpha: 0.34)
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
