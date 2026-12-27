import DaijinCore
import MapKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// The map itself: an `MKMapView`, because only it clusters pins and reuses
/// their views. Muted and flat, with Apple's own places hidden and no pitch.
///
/// Everything around it is SwiftUI and talks to it through this object: what
/// to show, what is selected, where to look. The camera never moves while a
/// finger is on the map.
final class MapCanvas: NSObject, MKMapViewDelegate {
    let view = MKMapView(frame: .zero)

    /// The user picked a pin, or tapped the empty map (`nil`).
    var onSelect: (Pin?) -> Void = { _ in }
    /// The map came to rest here, this many metres across.
    var onSettle: (_ centre: CLLocationCoordinate2D, _ width: CLLocationDistance) -> Void = { _, _ in }
    /// The map found the user.
    var onLocate: (CLLocationCoordinate2D) -> Void = { _ in }
    /// Whether the map is still centred on the user since locate was tapped.
    private(set) var isOnUser = false {
        didSet { if isOnUser != oldValue { onFollow(isOnUser) } }
    }
    var onFollow: (Bool) -> Void = { _ in }
    /// Whether the map waits for the iPhone to say where it is, to go there.
    private(set) var isSeeking = false {
        didSet { if isSeeking != oldValue { onSeek(isSeeking) } }
    }
    var onSeek: (Bool) -> Void = { _ in }

    private let art: PinArt
    private var annotations: [Place.ID: PlaceAnnotation] = [:]
    private var chosen: PlaceAnnotation?
    private(set) var tier = MapTier.neighbourhood
    private let touch = TouchWatcher()
    private let wash = Wash()
    /// How much of the bottom a sheet covers.
    private var covered: CGFloat = 0
    /// MapKit reports a deselection for changes this object made itself.
    private var isArranging = false
    /// A place to select once the camera has arrived over it.
    private var awaited: Place.ID?
    /// Pins added since the last pass, to land instead of fading in.
    private var landing: (place: Place.ID, isNew: Bool)?
    /// Pins handed to the map again because their group changed, with the size they had.
    private var resized: [Place.ID: CGFloat] = [:]
    private var isRetiering = false
    /// Until the map has come to rest on its first view.
    private var isOpening = true
    private var recentre: Task<Void, Never>?

    private var cat: CatAnnotation?
    private let seat = CatSeat()
    private var catPlace: Place.ID?
    private var catMove: Task<Void, Never>?
    /// Counts the times the cat sat down at a new place, for the haptic.
    var onCatLanded: () -> Void = {}

    init(moments: MomentFiles) {
        art = PinArt(moments: moments)
        super.init()
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        style.showsTraffic = false
        view.preferredConfiguration = style
        view.isPitchEnabled = false
        view.isRotateEnabled = false
        view.showsCompass = false
        view.showsScale = false
        view.showsUserTrackingButton = false
        // The dot that says "you" is ink like everything else.
        view.tintColor = .label
        view.insetsLayoutMarginsFromSafeArea = false
        // Never closer than a street corner, never further than both cities at once.
        view.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 350, maxCenterCoordinateDistance: 900_000)
        view.register(PlacePinView.self, forAnnotationViewWithReuseIdentifier: PlacePinView.reuse)
        view.register(ClusterPinView.self, forAnnotationViewWithReuseIdentifier: ClusterPinView.reuse)
        view.register(CatPinView.self, forAnnotationViewWithReuseIdentifier: CatPinView.reuse)
        view.delegate = self
        view.addOverlay(wash, level: .aboveRoads)
        view.addGestureRecognizer(touch)
        touch.onLift = { [weak self] in self?.fingerLifted() }
        view.accessibilityIdentifier = "map"
        view.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: MKMapView, _: UITraitCollection) in
            self?.repaintWash()
        }
    }

    // MARK: - What is on the map

    /// Replaces the pins. A pin that stays keeps its view.
    func show(_ pins: [Pin], landing arrival: Place.ID? = nil) {
        isArranging = true
        defer { isArranging = false }
        var stale = annotations
        var added: [PlaceAnnotation] = [], removed: [PlaceAnnotation] = []
        for pin in pins {
            if let annotation = stale.removeValue(forKey: pin.id) {
                guard annotation.pin != pin else { continue }
                guard annotation.stands(for: pin) else {
                    let moved = PlaceAnnotation(pin)
                    moved.isChosen = annotation.isChosen
                    if chosen === annotation { chosen = moved }
                    annotations[pin.id] = moved
                    removed.append(annotation)
                    added.append(moved)
                    continue
                }
                // Another kind clusters with other pins, so the map has to meet it again.
                let isSameKind = annotation.pin.kind == pin.kind && annotation.pin.group == pin.group
                annotation.pin = pin
                if isSameKind || annotation.isChosen {
                    refresh(annotation)
                } else {
                    removed.append(annotation)
                    added.append(annotation)
                }
            } else {
                let annotation = PlaceAnnotation(pin)
                annotations[pin.id] = annotation
                added.append(annotation)
            }
        }
        for (id, annotation) in stale {
            // A place found in search stays while its sheet is open.
            if annotation.isChosen {
                annotation.pin.kind = .found
                refresh(annotation)
                continue
            }
            annotations[id] = nil
            removed.append(annotation)
        }
        if let arrival, let annotation = annotations[arrival] {
            let isNew = added.contains(annotation) && !removed.contains(annotation)
            landing = (arrival, isNew)
            if !isNew { (view.view(for: annotation) as? MarkView)?.land(isNew: false) }
        }
        view.removeAnnotations(removed)
        view.addAnnotations(added)
        if let chosen, view.selectedAnnotations.isEmpty { view.selectAnnotation(chosen, animated: false) }
        // The map may have come to rest before its pins were read.
        if isOpening { settle() }
    }

    /// Draws a pin again after its place changed. In a cluster, the cluster.
    private func refresh(_ annotation: PlaceAnnotation) {
        if let pin = view.view(for: annotation) as? MarkView { return pin.refresh() }
        for case let cluster as MKClusterAnnotation in view.annotations where cluster.memberAnnotations.contains(where: { $0 === annotation }) {
            (view.view(for: cluster) as? MarkView)?.refresh()
        }
    }

    /// Puts the cat on a place, or on the ground at `spot` when nothing was
    /// visited yet. It sinks where it was and rises at the new place; it never slides.
    func sitCat(on place: Place.ID?, at spot: CLLocationCoordinate2D) {
        guard let cat else {
            let cat = CatAnnotation(spot)
            self.cat = cat
            catPlace = place
            view.addAnnotation(cat)
            return
        }
        guard place != catPlace || (place == nil && !cat.coordinate.isNear(spot)) else { return }
        catPlace = place
        catMove?.cancel()
        catMove = Task { [weak self] in
            guard let self else { return }
            seat.isDown = true
            try? await Task.sleep(for: Motion.fadeDuration)
            guard !Task.isCancelled else { return }
            cat.coordinate = spot
            seatCat()
            seat.arrivals += 1
            seat.isDown = false
            onCatLanded()
        }
    }

    /// The cat gets up from its place to look for one, and sits down there again.
    func letCatOut(_ isOut: Bool) {
        guard cat != nil, seat.isDown != isOut else { return }
        if !isOut { seat.arrivals += 1 }
        seat.isDown = isOut
    }

    // MARK: - Selection

    /// Selects a pin from outside the map, such as a search result, and brings
    /// it into view. `nil` clears the selection.
    func choose(_ pin: Pin?, flying: Bool = false) {
        guard let pin else { return setChosen(nil) }
        let annotation = annotations[pin.id] ?? {
            let annotation = PlaceAnnotation(pin)
            annotations[pin.id] = annotation
            return annotation
        }()
        setChosen(annotation)
        if flying {
            awaited = pin.id
            look(at: annotation.coordinate, width: 1_100, isAbove: true)
        }
    }

    private func setChosen(_ annotation: PlaceAnnotation?) {
        guard annotation !== chosen else { return }
        isArranging = true
        defer { isArranging = false }
        if let old = chosen {
            old.isChosen = false
            if old.pin.kind == .found {
                annotations[old.pin.id] = nil
                view.removeAnnotation(old)
            } else {
                rejoin(old)
            }
            view.deselectAnnotation(old, animated: false)
        }
        chosen = annotation
        guard let annotation else { return seatCat() }
        // Looking at a place, nobody wants to be taken elsewhere.
        isSeeking = false
        annotation.isChosen = true
        rejoin(annotation)
        view.selectAnnotation(annotation, animated: false)
        seatCat()
    }

    /// The selected pin leaves its cluster, and returns to it afterwards. The
    /// map only sorts a pin into another group when it meets it again, so the
    /// pin is handed over anew and grows out of the size it had.
    private func rejoin(_ annotation: PlaceAnnotation) {
        if let pin = view.view(for: annotation) as? MarkView { resized[annotation.pin.id] = pin.markSide }
        else { resized[annotation.pin.id] = 0 }
        view.removeAnnotation(annotation)
        view.addAnnotation(annotation)
    }

    /// A sheet covers this much of the bottom. The selected pin moves clear of it.
    func cover(_ height: CGFloat) {
        guard abs(height - covered) > 1 else { return }
        covered = height
        // A sheet says this at every step of a drag. The map follows once it
        // rests: moving under a sheet that is still moving stops the sheet.
        recentre?.cancel()
        recentre = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            self?.keepChosenInView()
        }
    }

    private func keepChosenInView(always: Bool = false) {
        guard let chosen, awaited == nil, view.bounds.height > 0, !touch.isDown else { return }
        // A sheet at full height leaves no map to show the pin on.
        guard covered < view.bounds.height * 0.7 else { return }
        let margins = view.layoutMargins
        // Where the pin, the cat on it and the name under it all show.
        let clear = CGRect(
            x: 48, y: margins.top + 44, width: view.bounds.width - 96,
            height: view.bounds.height - margins.top - 44 - max(covered, margins.bottom) - 76
        )
        guard clear.height > 0 else { return }
        let point = view.convert(chosen.coordinate, toPointTo: view)
        guard always || !clear.contains(point) else { return }
        let target = CGPoint(x: view.bounds.midX, y: clear.midY)
        let scale = view.visibleMapRect.width / view.bounds.width
        var centre = MKMapPoint(view.centerCoordinate)
        centre.x += (point.x - target.x) * scale
        centre.y += (point.y - target.y) * scale
        // A short way, which the map draws itself.
        let isMoving = !UIAccessibility.isReduceMotionEnabled && view.window != nil && UIView.areAnimationsEnabled
        view.setCenter(centre.coordinate, animated: isMoving)
    }

    // MARK: - Camera

    /// Looks at a point with this many metres across the screen. A long way is
    /// a flight, which the system draws.
    func look(at coordinate: CLLocationCoordinate2D, width: CLLocationDistance, animated: Bool = true, isAbove: Bool = false) {
        guard !touch.isDown else { return }
        isOnUser = false
        var centre = coordinate
        if isAbove {
            // Room for the sheet that is about to open under the place.
            let lift = max(covered, 150) / 2 * (width / max(view.bounds.width, 320))
            centre.latitude -= lift / 111_320
        }
        let region = MKCoordinateRegion(center: centre, latitudinalMeters: 100, longitudinalMeters: width)
        let isFar = !view.visibleMapRect.insetBy(dx: -view.visibleMapRect.width, dy: -view.visibleMapRect.height).contains(MKMapPoint(centre))
        let isMoving = animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil && UIView.areAnimationsEnabled
        view.setRegion(region, animated: isMoving)
        guard isMoving else { return settle() }
        // A move to where the map already is ends without a word from the map.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(isFar ? 2.5 : 1))
            if let self, self.awaited != nil { self.settled() }
        }
    }

    /// Slides the map a little, before anyone has touched it, so that none of the
    /// user's own places opens under the controls. As far as it takes and no further.
    private func uncoverOwnPins(widening: Int = 0) {
        let size = view.bounds.size, margins = view.layoutMargins, radius: CGFloat = 26
        let points = annotations.values.filter { $0.pin.kind != .starter && $0.pin.kind != .friend }.map { view.convert($0.coordinate, toPointTo: view) }
            .filter { (-radius...size.width + radius).contains($0.x) }
        func covered(by shift: CGFloat) -> Int {
            points.count { point in
                let y = point.y + shift
                guard y > -radius, y < size.height + radius else { return false }
                // Locate stands above the capture button, at the trailing side only.
                let foot = point.x > size.width - margins.right - MapChrome.captureSide - radius ? margins.bottom + Row.target + Space.row : margins.bottom
                return y < margins.top + radius || y > size.height - foot - radius
            }
        }
        let shifts = stride(from: CGFloat(0), through: 160, by: 8).flatMap { [-$0, $0] }
        // The first of the best: the shortest way.
        guard let shift = shifts.min(by: { covered(by: $0) < covered(by: $1) }) else { return }
        if covered(by: shift) > 0, widening < 3, MapTier(metresPerPoint: metresPerPoint * 1.06) == MapTier(metresPerPoint: metresPerPoint) {
            // Something stays covered either way, so it steps back a little, and
            // never so far that the photos turn into dots.
            var region = view.region
            region.span.latitudeDelta *= 1.06
            region.span.longitudeDelta *= 1.06
            view.setRegion(region, animated: false)
            return uncoverOwnPins(widening: widening + 1)
        }
        guard shift != 0 else { return }
        var centre = MKMapPoint(view.centerCoordinate)
        centre.y -= shift * view.visibleMapRect.width / size.width
        view.setCenter(centre.coordinate, animated: false)
    }

    /// Flies to the user, asking the map to find them first if it hasn't.
    func lookAtUser() {
        view.showsUserLocation = true
        guard let location = view.userLocation.location else {
            isSeeking = true
            return
        }
        look(at: location.coordinate, width: max(1_400, min(metresPerPoint * view.bounds.width, 3_000)))
        isOnUser = true
    }

    /// The iPhone took too long, and the map stays where it is.
    func stopSeeking() { isSeeking = false }

    /// Goes to the nearest of these spots when none of them is in view.
    func bring(_ spots: [CLLocationCoordinate2D]) {
        let points = spots.map { MKMapPoint($0) }, seen = view.visibleMapRect, centre = MKMapPoint(view.centerCoordinate)
        guard !points.contains(where: { seen.contains($0) }),
              let nearest = points.min(by: { $0.distance(to: centre) < $1.distance(to: centre) }) else { return }
        look(at: nearest.coordinate, width: min(width, City.openingWidth))
    }

    /// Shows the dot without moving the map.
    func showUser() {
        view.showsUserLocation = true
    }

    /// The chrome around the map: the legal line and the logical middle stay clear of it.
    func setMargins(_ margins: UIEdgeInsets) {
        if view.layoutMargins != margins { view.layoutMargins = margins }
    }

    private var metresPerPoint: Double {
        guard view.bounds.width > 0 else { return 0 }
        return view.visibleMapRect.width / view.bounds.width * MKMetersPerMapPointAtLatitude(view.centerCoordinate.latitude)
    }

    /// Metres across the screen.
    var width: CLLocationDistance { metresPerPoint * view.bounds.width }

    private func fingerLifted() {
        // What waited for the finger: nothing moves under it, so check again now.
        keepChosenInView()
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        switch annotation {
        case is MKUserLocation:
            return nil
        case let cluster as MKClusterAnnotation:
            let pin = mapView.dequeueReusableAnnotationView(withIdentifier: ClusterPinView.reuse, for: cluster)
            (pin as? MarkView).map(prepare)
            return pin
        case let cat as CatAnnotation:
            let pin = mapView.dequeueReusableAnnotationView(withIdentifier: CatPinView.reuse, for: cat)
            (pin as? CatPinView)?.seat(seat)
            return pin
        default:
            let pin = mapView.dequeueReusableAnnotationView(withIdentifier: PlacePinView.reuse, for: annotation)
            (pin as? MarkView).map(prepare)
            return pin
        }
    }

    private func prepare(_ pin: MarkView) {
        pin.art = art
        pin.tier = tier
        pin.refresh()
    }

    func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
        for case let pin as MarkView in views {
            let place = (pin.annotation as? PlaceAnnotation)?.pin.id
            if let place, place == landing?.place {
                pin.land(isNew: landing?.isNew ?? false)
                landing = nil
            } else if let place, let side = resized.removeValue(forKey: place) {
                pin.grow(from: side)
            } else {
                pin.fadeIn()
            }
        }
        seatCat()
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        guard !isArranging else { return }
        switch view.annotation {
        case let cluster as MKClusterAnnotation:
            mapView.deselectAnnotation(cluster, animated: false)
            // Places at one address never come apart, however close. Then a
            // tap takes the newest, and the next tap the next.
            let pin = view as? ClusterPinView
            if let one = pin?.lead ?? (metresPerPoint < 1.2 ? pin?.newest : nil) {
                setChosen(one)
                onSelect(one.pin)
            } else {
                zoom(into: cluster)
            }
        case let place as PlaceAnnotation:
            setChosen(place)
            onSelect(place.pin)
        default:
            // The cat and the user's dot select nothing.
            if let annotation = view.annotation { mapView.deselectAnnotation(annotation, animated: false) }
        }
    }

    func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
        guard !isArranging, let place = view.annotation as? PlaceAnnotation, place === chosen else { return }
        // Tapping another pin deselects this one first. Wait and see.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.chosen === place, self.view.selectedAnnotations.isEmpty else { return }
            self.setChosen(nil)
            self.onSelect(nil)
        }
    }

    /// Closer, until the places in a cluster stand apart.
    private func zoom(into cluster: MKClusterAnnotation) {
        let points = cluster.memberAnnotations.map { MKMapPoint($0.coordinate) }
        var rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        // Places at one address never come apart. Go to the street and stop.
        let least = 400 / MKMetersPerMapPointAtLatitude(cluster.coordinate.latitude)
        if rect.width < least { rect = rect.insetBy(dx: (rect.width - least) / 2, dy: 0) }
        if rect.height < least { rect = rect.insetBy(dx: 0, dy: (rect.height - least) / 2) }
        let padding = UIEdgeInsets(top: 72, left: 56, bottom: 72 + covered, right: 56)
        let isMoving = !UIAccessibility.isReduceMotionEnabled && UIView.areAnimationsEnabled
        view.setVisibleMapRect(rect, edgePadding: padding, animated: isMoving)
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        // The map is in the middle of sorting its pins when it says this, and
        // a new tier makes it sort them again. So: right after.
        guard !isRetiering, MapTier(metresPerPoint: metresPerPoint) != tier else { return }
        isRetiering = true
        DispatchQueue.main.async { [weak self] in
            self?.isRetiering = false
            self?.retier()
        }
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        // Only a finger can take the map away from the user's dot.
        if touch.isDown {
            isOnUser = false
            isSeeking = false
            // The user has taken the map somewhere: its first view is over.
            isOpening = false
        }
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        settle()
    }

    private func settle() {
        DispatchQueue.main.async { [weak self] in self?.settled() }
    }

    private func settled() {
        if isOpening, !annotations.isEmpty, view.bounds.height > 0, view.layoutMargins.bottom > MapChrome.captureSide {
            isOpening = false
            if !touch.isDown, chosen == nil { uncoverOwnPins() }
        }
        retier()
        seatCat()
        if let id = awaited, let annotation = annotations[id] {
            awaited = nil
            isArranging = true
            if view.selectedAnnotations.isEmpty { view.selectAnnotation(annotation, animated: false) }
            isArranging = false
        }
        onSettle(view.centerCoordinate, width)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard let location = userLocation.location else { return }
        onLocate(location.coordinate)
        if isSeeking {
            isSeeking = false
            lookAtUser()
        }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        let renderer = WashRenderer(overlay: overlay)
        renderer.color = washColor.cgColor
        return renderer
    }

    // MARK: - Tiers

    private func retier() {
        let metres = metresPerPoint
        guard metres > 0 else { return }
        let next = MapTier(metresPerPoint: metres)
        guard next != tier else { return }
        tier = next
        for annotation in view.annotations {
            (view.view(for: annotation) as? MarkView)?.tier = next
        }
        seatCat()
    }

    /// The cat sits on whatever stands for its place right now: the pin, or
    /// the cluster the pin went into.
    private func seatCat() {
        guard let cat, let seat = view.view(for: cat) as? CatPinView else { return }
        guard let catPlace, let home = annotations[catPlace] else { return seat.seatSide = 0 }
        if let pin = view.view(for: home) as? MarkView {
            if !cat.coordinate.isNear(home.coordinate) { cat.coordinate = home.coordinate }
            seat.seatSide = pin.markSide
            return
        }
        let cluster = view.annotations.lazy.compactMap { $0 as? MKClusterAnnotation }
            .first { $0.memberAnnotations.contains { $0 === home } }
        if let cluster, let pin = view.view(for: cluster) as? MarkView {
            if !cat.coordinate.isNear(cluster.coordinate) { cat.coordinate = cluster.coordinate }
            seat.seatSide = pin.markSide
        }
    }

    // MARK: - Muting

    private var washColor: UIColor {
        UIColor.mapWash.resolvedColor(with: view.traitCollection)
    }

    private func repaintWash() {
        guard let renderer = view.renderer(for: wash) as? WashRenderer else { return }
        renderer.color = washColor.cgColor
        renderer.setNeedsDisplay()
    }
}

/// The SwiftUI side of the canvas.
struct MapCanvasView: UIViewRepresentable {
    let canvas: MapCanvas
    /// What the chrome around the map takes on each side.
    var margins: EdgeInsets

    func makeUIView(context: Context) -> MKMapView { canvas.view }

    func updateUIView(_ view: MKMapView, context: Context) {
        canvas.setMargins(UIEdgeInsets(top: margins.top, left: margins.leading, bottom: margins.bottom, right: margins.trailing))
    }
}

// MARK: - Pieces

/// Covers the whole world, so the veil is under every pin wherever the map goes.
/// The map reads it while it draws tiles on other threads.
private nonisolated final class Wash: NSObject, MKOverlay, Sendable {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
}

private nonisolated final class WashRenderer: MKOverlayRenderer, @unchecked Sendable {
    /// Read while tiles are drawn on other threads, and only ever replaced whole.
    nonisolated(unsafe) var color = CGColor(gray: 0, alpha: 0)

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        context.setFillColor(color)
        context.fill(rect(for: mapRect))
    }
}

/// Knows whether a finger is on the map, and takes nothing from the map's own gestures.
private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) var isDown = false
    var onLift: () -> Void = {}
    private var count = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        count += touches.count
        isDown = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }

    override func reset() {
        count = 0
        if isDown {
            isDown = false
            onLift()
        }
    }

    private func lift(_ touches: Int) {
        count = max(0, count - touches)
        guard count == 0 else { return }
        state = .failed
    }

    // It only watches: nothing the map recognises ends it, and it ends nothing.
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private extension CLLocationCoordinate2D {
    func isNear(_ other: CLLocationCoordinate2D) -> Bool {
        abs(latitude - other.latitude) < 0.000_001 && abs(longitude - other.longitude) < 0.000_001
    }
}
