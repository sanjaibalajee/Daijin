import DaijinCore
import SwiftUI

/// The maps the way can open in.
enum MapsApp: String, CaseIterable, Identifiable {
    case apple, google

    var id: Self { self }

    var name: String {
        switch self {
        case .apple: "Apple Maps"
        case .google: "Google Maps"
        }
    }

    /// iOS only answers for the schemes that Info.plist names.
    static var hasGoogle: Bool { URL(string: "comgooglemaps://").map(UIApplication.shared.canOpenURL) ?? false }

    /// The one the user chose. `nil` until they were asked, which needs both.
    static let key = "mapsApp"

    /// Hands over the spot, and Apple's gets its name too.
    func open(_ coordinate: Coordinate, name: String) {
        switch self {
        case .apple: MapDirections.open(coordinate, name: name)
        case .google:
            guard let way = URL(string: "comgooglemaps://?daddr=\(coordinate.latitude),\(coordinate.longitude)") else { return }
            UIApplication.shared.open(way)
        }
    }
}

/// The way there. With Google Maps on the iPhone the first tap asks which one,
/// and from then on it opens; held down, it asks again.
struct DirectionsButton<Label: View>: View {
    var coordinate: Coordinate
    var name: String
    @ViewBuilder var label: Label
    @AppStorage(MapsApp.key) private var chosen: MapsApp?

    var body: some View {
        if !MapsApp.hasGoogle {
            Button { MapsApp.apple.open(coordinate, name: name) } label: { label }
        } else if let chosen {
            Menu { choices } label: { label } primaryAction: { chosen.open(coordinate, name: name) }
                .accessibilityHint("Opens \(chosen.name)")
        } else {
            Menu { choices } label: { label }
        }
    }

    private var choices: some View {
        ForEach(MapsApp.allCases) { one in
            Button(one.name) {
                chosen = one
                one.open(coordinate, name: name)
            }
        }
    }
}
