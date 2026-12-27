import DaijinCore
import MapKit
import SwiftUI

/// A place on the map. The view reads `pin` again whenever it changes.
final class PlaceAnnotation: NSObject, MKAnnotation {
    var pin: Pin
    // The map may ask for these from any thread.
    nonisolated let coordinate: CLLocationCoordinate2D
    nonisolated let title: String?
    /// Drawn large with the persimmon ring, and never part of a cluster.
    var isChosen = false

    init(_ pin: Pin) {
        self.pin = pin
        coordinate = pin.place.coordinate.location
        title = pin.place.name
    }

    /// The map reads the spot and the name once, so a place that was moved or
    /// renamed needs an annotation of its own.
    func stands(for pin: Pin) -> Bool {
        self.pin.place.coordinate == pin.place.coordinate && self.pin.place.name == pin.place.name
    }
}

/// What every pin on the map shares: a mark, drawn by `PinArt` as a plain
/// picture, laid out so its middle stands on the coordinate.
class MarkView: MKAnnotationView {
    weak var art: PinArt?
    var tier = MapTier.neighbourhood {
        didSet { if tier != oldValue { refresh() } }
    }

    fileprivate let mark = UIImageView()
    fileprivate let caption = UIImageView()
    /// The mark's size, which the cat sits on.
    private(set) var markSide: CGFloat = 0
    private var reading: Task<Void, Never>?
    private var shown: PinLook?
    /// The picture that was there before, on its way out.
    private var ghost: UIImageView?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        addSubview(caption)
        addSubview(mark)
        isAccessibilityElement = true
        accessibilityTraits = .button
        collisionMode = .rectangle
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (view: MarkView, _: UITraitCollection) in
            view.shown = nil
            view.refresh()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Pins are made in code") }

    override func prepareForReuse() {
        super.prepareForReuse()
        reading?.cancel()
        reading = nil
        shown = nil
        ghost?.removeFromSuperview()
        ghost = nil
        mark.alpha = 1
        caption.alpha = 1
        caption.isHidden = true
        mark.image = nil
        caption.image = nil
        transform = .identity
        alpha = 1
    }

    /// Reads the annotation again. Subclasses say what to show.
    func refresh() {}

    /// Shows a look and, close up, a name under it.
    fileprivate func show(_ look: PinLook, name: String?, isQuiet: Bool) {
        guard let art else { return }
        let picture = art.picture(look, traits: traitCollection)
        // Already on the map: what it was fades into what it is.
        let before = shown == nil || shown == look || window == nil ? nil : (image: mark.image, side: mark.bounds.width)
        let hadName = shown != nil && !caption.isHidden
        let label = name.map { art.caption($0, isQuiet: isQuiet, traits: traitCollection) }
        let size = picture.size
        let width = max(size.width, label?.size.width ?? 0)
        // The name tucks under the mark, into the room its rim takes anyway.
        let height = size.height + (label.map { $0.size.height - 2 } ?? 0)
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        mark.transform = .identity
        mark.image = picture.image
        mark.frame = CGRect(x: (width - size.width) / 2, y: 0, width: size.width, height: size.height)
            .insetBy(dx: -PinArt.bleed, dy: -PinArt.bleed)
        caption.image = label?.image
        caption.isHidden = label == nil
        if let label {
            caption.frame = CGRect(x: (width - label.size.width) / 2, y: size.height - 2, width: label.size.width, height: label.size.height)
        }
        // The mark's middle stays on the coordinate whatever hangs under it.
        centerOffset = CGPoint(x: 0, y: (height - size.height) / 2)
        markSide = size.width

        shown = look
        if let before, let image = before.image { crossFade(from: image, side: before.side) }
        if label != nil, !hadName, before != nil {
            caption.alpha = 0
            Motion.animate(Motion.fade) { self.caption.alpha = 1 }
        }

        // A photo that wasn't read yet stands as a blank disc until it is.
        reading?.cancel()
        reading = nil
        if !art.isReady(look) {
            reading = Task { [weak self] in
                await art.prepare(look)
                guard !Task.isCancelled, let self, self.shown == look else { return }
                let blank = self.mark.image, picture = art.picture(look, traits: self.traitCollection).image
                // It didn't get here: the disc stays, and is tried again with the next look.
                guard picture !== blank else { return }
                self.mark.image = picture
                if let blank, self.window != nil { self.crossFade(from: blank, side: self.mark.bounds.width) }
            }
        }
    }

    /// The larger of the two pictures is the one that comes or goes, over the
    /// other. So the map never shows through a pin that is changing.
    private func crossFade(from image: UIImage, side: CGFloat) {
        ghost?.removeFromSuperview()
        let old = UIImageView(image: image)
        old.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        old.center = mark.center
        ghost = old
        let grows = mark.bounds.width >= side
        if grows { insertSubview(old, belowSubview: mark) } else { insertSubview(old, aboveSubview: mark) }
        mark.alpha = grows ? 0 : 1
        Motion.animate(Motion.fade) {
            if grows { self.mark.alpha = 1 } else { old.alpha = 0 }
        } completion: { [weak self] in
            old.removeFromSuperview()
            if self?.ghost === old { self?.ghost = nil }
        }
    }

    /// A pin is easy to hit however small its dot is.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        target.contains(point)
    }

    private var target: CGRect {
        let middle = CGPoint(x: bounds.midX, y: markSide / 2)
        return bounds.union(CGRect(x: middle.x - Row.target / 2, y: middle.y - Row.target / 2, width: Row.target, height: Row.target))
    }

    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(target, in: self) }
        set {}
    }

    /// The selected pin grows out of the size it had, and shrinks back to its own.
    func grow(from side: CGFloat) {
        guard side > 0, markSide > 0, side != markSide, !UIAccessibility.isReduceMotionEnabled else { return }
        let from = side / markSide
        mark.transform = CGAffineTransform(scaleX: from, y: from)
        Motion.animate(Motion.quick) { self.mark.transform = .identity }
    }

    /// A pin that shows up by itself, on launch or while panning, only fades in.
    func fadeIn() {
        alpha = 0
        Motion.animate(Motion.fade) { self.alpha = 1 }
    }

    /// A place visited just now lands: up from its foot, once.
    func land(isNew: Bool) {
        guard !UIAccessibility.isReduceMotionEnabled else { return fadeIn() }
        let foot = CGAffineTransform(translationX: 0, y: bounds.height / 2)
        let scale: CGFloat = isNew ? 0.6 : 1.18
        transform = foot.scaledBy(x: scale, y: scale).translatedBy(x: 0, y: -bounds.height / 2)
        alpha = isNew ? 0 : 1
        Motion.animate(Motion.arrive) {
            self.transform = .identity
            self.alpha = 1
        }
    }
}

private extension MKAnnotationViewZPriority {
    /// Over the starter places and under the user's own.
    static let friends = MKAnnotationViewZPriority(rawValue: 250)
}

final class PlacePinView: MarkView {
    static let reuse = "place"

    override var annotation: (any MKAnnotation)? {
        didSet { refresh() }
    }

    override func refresh() {
        guard let place = annotation as? PlaceAnnotation else { return }
        let pin = place.pin, isChosen = place.isChosen
        let isStarter = pin.group == .starter, isFriends = pin.kind == .friend, isClosed = pin.kind == .closed
        // The selected pin stands alone. Starter places gather among themselves,
        // and so do friends': a number on the map is never of both.
        let group = isChosen ? nil : pin.group?.rawValue
        // A starter place yields to everything else, and a friend's to the user's own.
        let priority: MKFeatureDisplayPriority = isChosen ? .required : isStarter
            ? MKFeatureDisplayPriority(rawValue: MKFeatureDisplayPriority.defaultLow.rawValue - 100 + Float(min(max(pin.fame, 0), 100)))
            : isFriends || isClosed ? .defaultHigh : .required
        // Each of these makes the map sort its pins again, and it loses its
        // place if that happens while it is sorting. They only ever differ on a
        // view the map hasn't taken yet: `MapCanvas` hands a pin over again
        // when its group changes.
        if clusteringIdentifier != group { clusteringIdentifier = group }
        if displayPriority != priority { displayPriority = priority }
        let depth: MKAnnotationViewZPriority = isChosen ? .max : isStarter ? .min : isFriends ? .friends : .defaultUnselected
        if zPriority != depth { zPriority = depth }
        if selectedZPriority != .max { selectedZPriority = .max }
        let look = PinLook(pin, tier: tier, isChosen: isChosen)
        show(look, name: pin.isNamed && (tier == .street || isChosen) ? pin.place.name : nil, isQuiet: (isStarter || isFriends || isClosed) && !isChosen)
        accessibilityLabel = pin.spoken
        accessibilityIdentifier = "pin"
        accessibilityValue = isChosen ? "Selected" : nil
    }
}

final class ClusterPinView: MarkView {
    static let reuse = "cluster"

    override var annotation: (any MKAnnotation)? {
        didSet { refresh() }
    }

    var members: [PlaceAnnotation] {
        ((annotation as? MKClusterAnnotation)?.memberAnnotations ?? []).compactMap { $0 as? PlaceAnnotation }
    }

    /// Starter places that would overlap where they have a symbol. The best known
    /// one is drawn, and stands for the rest until the map is closer.
    var lead: PlaceAnnotation? {
        let members = members
        guard members.allSatisfy({ $0.pin.group == .starter }),
              tier == .street || tier == .neighbourhood && members.contains(where: { $0.pin.isNotable }) else { return nil }
        return members.max { ($0.pin.fame, $1.pin.place.name) < ($1.pin.fame, $0.pin.place.name) }
    }

    /// The place visited last among these.
    var newest: PlaceAnnotation? {
        members.max { ($0.pin.lastVisitAt ?? .distantPast) < ($1.pin.lastVisitAt ?? .distantPast) }
    }

    override func refresh() {
        let pins = members.map(\.pin)
        guard !pins.isEmpty else { return }
        // The map gives a cluster the priority of its members, so a cluster of
        // starter places yields like they do. Nothing to set here.
        let isStarter = pins.allSatisfy { $0.group == .starter }
        let isFriends = pins.allSatisfy { $0.kind == .friend }
        let depth: MKAnnotationViewZPriority = isStarter ? .min : isFriends ? .friends : .defaultUnselected
        if zPriority != depth { zPriority = depth }
        if let lead = lead?.pin {
            show(PinLook(lead, tier: tier, isChosen: false), name: tier == .street ? lead.place.name : nil, isQuiet: true)
            accessibilityLabel = lead.spoken
            accessibilityHint = nil
            accessibilityIdentifier = "pin"
            return
        }
        show(PinLook(cluster: pins, tier: tier), name: nil, isQuiet: isStarter)
        let name = newest?.pin.place.name
        let waits = pins.lazy.compactMap(\.sticker).first.map { ", \($0.words)" } ?? ""
        accessibilityLabel = isStarter || name == nil
            ? "\(pins.count) places"
            : "\(pins.count) places\(isFriends ? " where friends have been" : ""), \(name ?? "") and \(pins.count - 1) more\(waits)"
        accessibilityHint = "Zooms in"
        accessibilityIdentifier = "pin-cluster"
    }
}

// MARK: - The cat

/// Where the cat sits: the place visited last.
final class CatAnnotation: NSObject, MKAnnotation {
    /// Only ever set on the main thread; the map may read it from any.
    @objc nonisolated(unsafe) dynamic var coordinate: CLLocationCoordinate2D

    init(_ coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
    }
}

/// What the cat is doing, shared between the map and the drawing.
@Observable
final class CatSeat {
    /// Sunk out of sight, on its way to another place.
    var isDown = false
    /// Counts the times it sat down somewhere, so each is a fresh arrival.
    var arrivals = 0
}

private struct MapCat: View {
    var seat: CatSeat

    var body: some View {
        CatView(pose: .sit)
            .id(seat.arrivals)
            .scaleEffect(y: seat.isDown ? 0.02 : 1, anchor: .bottom)
            .opacity(seat.isDown ? 0 : 1)
            // It sinks on a curve and rises with the cat's own arrival.
            .animation(seat.isDown ? Motion.gentle(Motion.fade) : nil, value: seat.isDown)
            .frame(width: CatPinView.width, height: CatPinView.height, alignment: .bottom)
            .environment(\.scenePhase, .active)
    }
}

/// The one hosted view on the map. It is decoration: touches pass through to
/// the pin under it, and VoiceOver skips it.
final class CatPinView: MKAnnotationView {
    static let reuse = "cat"
    static let width: CGFloat = 40
    static let height: CGFloat = 34

    private var host: UIHostingController<MapCat>?

    /// The size of the pin it sits on. Zero when it sits on the ground.
    var seatSide: CGFloat = 0 {
        didSet { if seatSide != oldValue { sit(animated: true) } }
    }

    func seat(_ seat: CatSeat) {
        guard host == nil else { return }
        let host = UIHostingController(rootView: MapCat(seat: seat))
        host.view.backgroundColor = .clear
        host.view.frame = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        host.safeAreaRegions = []
        addSubview(host.view)
        self.host = host
        bounds = host.view.frame
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        displayPriority = .required
        collisionMode = .none
        zPriority = .max
        selectedZPriority = .max
        canShowCallout = false
        sit(animated: false)
    }

    /// Its paws rest just inside the top of the pin.
    private func sit(animated: Bool) {
        let offset = CGPoint(x: 0, y: seatSide == 0 ? -Self.height / 2 : -(seatSide / 2 + Self.height / 2 - 5))
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return centerOffset = offset }
        Motion.animate(Motion.quick) { self.centerOffset = offset }
    }
}
