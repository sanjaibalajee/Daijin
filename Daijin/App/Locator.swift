import CoreLocation
import DaijinCore
import Observation

/// Whether Daijin may know where the iPhone is, and where that was last.
///
/// Asked for "When In Use" and only when the user taps locate on the map (or,
/// later, the shutter). Nothing here keeps a history or leaves the iPhone.
@Observable
final class Locator: NSObject, CLLocationManagerDelegate {
    enum Access: Equatable {
        /// Never asked.
        case unknown
        case allowed
        /// Refused, or switched off for the whole iPhone.
        case refused
    }

    private(set) var access = Access.unknown
    /// The last place the system knew, without waiting for a new fix.
    private(set) var lastKnown: Coordinate?
    /// A test's stand-in. The system is never asked then, and the map shows no dot.
    let isPretending: Bool

    @ObservationIgnored private let manager: CLLocationManager?

    init(pretending coordinate: Coordinate? = nil) {
        isPretending = coordinate != nil
        manager = coordinate == nil ? CLLocationManager() : nil
        super.init()
        if let coordinate {
            access = .allowed
            lastKnown = coordinate
        } else {
            manager?.delegate = self
            read()
        }
    }

    /// Shows the system's question. Its answer arrives in `access`.
    func ask() {
        manager?.requestWhenInUseAuthorization()
    }

    /// The map found the user, which is fresher than what the system remembered.
    func found(_ coordinate: Coordinate) {
        if !isPretending { lastKnown = coordinate }
    }

    private func read() {
        guard let manager else { return }
        access = switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        case .denied, .restricted: .refused
        default: .unknown
        }
        if access == .allowed, let location = manager.location {
            lastKnown = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in read() }
    }
}
