import CoreLocation
import DaijinCore
import Observation

/// Whether Daijin may know where the iPhone is, and where that was last.
///
/// Asked for "When In Use" and only when the user taps locate on the map or
/// opens the camera. Nothing here keeps a history or leaves the iPhone.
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
    /// The newest fix since `startFixing`, and when it came.
    @ObservationIgnored private var newest: (fix: PlaceMatcher.Fix, at: Date)?
    @ObservationIgnored private var isFixing = false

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

    // MARK: - A fix for the shutter

    /// Starts looking for where the iPhone is, while the camera is open. Does
    /// nothing unless the user allowed location: the question is `ask()`'s.
    func startFixing() {
        guard let manager, access == .allowed, !isFixing else { return }
        isFixing = true
        newest = nil
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
    }

    func stopFixing() {
        guard isFixing else { return }
        isFixing = false
        manager?.stopUpdatingLocation()
    }

    /// Where the iPhone is now, and how many metres that may be off by. Waits
    /// a moment for a first or a better fix, and gives `nil` when location is
    /// off or nothing came: the user then says where they are.
    ///
    /// Only between `startFixing` and `stopFixing`. It never starts the search
    /// itself, so none outlives the camera.
    func fix(waitingUpTo patience: Duration = .seconds(3)) async -> PlaceMatcher.Fix? {
        if isPretending { return lastKnown.map { PlaceMatcher.Fix(coordinate: $0, accuracy: 10) } }
        guard isFixing else { return nil }
        let deadline = ContinuousClock.now + patience
        while isFixing, ContinuousClock.now < deadline {
            // Good enough to tell two doors apart, and not from before the camera opened.
            if let newest, newest.fix.accuracy <= 35 { return newest.fix }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { break }
        }
        return newest?.fix
    }

    private func took(_ coordinate: Coordinate, accuracy: Double, at time: Date) {
        let fix = PlaceMatcher.Fix(coordinate: coordinate, accuracy: accuracy)
        // An old reading the system kept is no fix for this photo.
        guard isFixing, fix.isUsable, time.timeIntervalSinceNow > -30 else { return }
        newest = (fix, time)
        lastKnown = coordinate
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let coordinate = Coordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
        let accuracy = last.horizontalAccuracy, time = last.timestamp
        Task { @MainActor in took(coordinate, accuracy: accuracy, at: time) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // No fix this time. The user picks the place.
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
