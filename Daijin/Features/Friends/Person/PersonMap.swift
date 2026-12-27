import DaijinCore
import MapKit
import SwiftUI

/// Where the page is scrolled to. The map alone reads it while a finger moves,
/// so the rest of the page isn't laid out again with every frame.
@Observable
final class PersonScroll {
    /// Points past the top. Negative while the page is pulled down, and no
    /// more than the map's height, where it stops mattering.
    var offset: CGFloat = 0
}

/// Their map across the top of the page, from edge to edge: a dot for each
/// town they shared visits from. A tap opens it full screen.
struct PersonMap: View {
    /// "Asha’s", or "Your".
    var name: String
    /// `nil` until they are read. The map's room is kept.
    var dots: [PersonDot]?
    /// The color of whose map it is.
    var tint: Tint
    /// How far the map reaches up under the bar.
    var top: CGFloat
    var scroll: PersonScroll
    var zoom: Namespace.ID
    var open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Below the bar.
    static let height: CGFloat = 208
    /// What the picture covers of its lower edge, and Apple's own line stays clear of.
    static let covered: CGFloat = 60
    static let source = "person-map"

    var body: some View {
        let height = Self.height + top
        ZStack {
            Color.surfaceRaised
            if let dots, !dots.isEmpty {
                PersonMapPicture(dots: dots, tint: tint, top: top).equatable().fades()
            }
        }
        .frame(height: height)
        .modifier(Drift(scroll: scroll, height: height, isStill: reduceMotion))
        .overlay {
            Button(action: open) { Color.clear.contentShape(.rect) }
                .buttonStyle(.plain)
                .disabled(dots?.isEmpty != false)
                .accessibilityLabel(label)
                .accessibilityHint("Opens the map")
                .accessibilityIdentifier("person-map")
        }
        .matchedTransitionSource(id: Self.source, in: zoom)
        .padding(.top, -top)
        .motion(Motion.fade, value: dots == nil)
    }

    private var label: String {
        guard let dots, !dots.isEmpty else { return "Map" }
        let shared = dots.count(where: \.isKnown)
        return "\(name) map" + (shared == 0 ? "" : shared == dots.count ? ", you know all of it" : ", you know \(shared) of \(dots.count) too")
    }

    /// The map lags behind the page a little, and grows when the page is
    /// pulled down, so there is never a gap above it.
    private struct Drift: ViewModifier {
        var scroll: PersonScroll
        var height: CGFloat
        var isStill: Bool

        func body(content: Content) -> some View {
            let offset = scroll.offset
            content
                .offset(y: isStill ? 0 : max(0, offset) * 0.35)
                .clipped()
                .scaleEffect(offset < 0 ? (height - offset) / height : 1, anchor: .bottom)
        }
    }
}

/// The map itself. It takes no finger: the page scrolls right over it.
private struct PersonMapPicture: View, Equatable {
    var dots: [PersonDot]
    var tint: Tint
    var top: CGFloat

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.top == other.top && one.tint == other.tint && one.dots.map(\.id) == other.dots.map(\.id) && one.dots.map(\.isKnown) == other.dots.map(\.isKnown)
            && one.dots.map(\.coordinate) == other.dots.map(\.coordinate)
    }

    var body: some View {
        Map(position: .constant(.rect(MKMapRect(around: dots.map(\.coordinate)))), interactionModes: []) {
            WorldWash()
            ForEach(dots) { dot in
                Annotation(dot.name, coordinate: dot.coordinate.location) { PersonDotMark(tint: tint, isKnown: dot.isKnown, placeCount: dot.placeCount) }
            }
        }
        .leavesTabBarAlone()
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .safeAreaPadding(.top, top)
        .safeAreaPadding(.bottom, PersonMap.covered)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Where they have been: filled. Where the user has been too: the same with a ring around it.
struct PersonDotMark: View {
    var tint: Tint
    var isKnown: Bool
    var placeCount: Int

    var body: some View {
        // From 10 points for one place to 18 for many.
        let side = min(18, 8 + 2 * CGFloat(max(1, placeCount)).squareRoot())
        Circle()
            .fill(tint.color)
            .frame(width: side, height: side)
            .overlay { Circle().stroke(Color.ground, lineWidth: 2).padding(-1) }
            .padding(5)
            .overlay { if isKnown { Circle().strokeBorder(tint.color, lineWidth: 2) } }
    }
}

/// The veil of every map in Daijin, over the whole world: friends travel.
struct WorldWash: MapContent {
    var body: some MapContent {
        let world = MKMapRect.world
        MapPolygon(points: [
            MKMapPoint(x: world.minX, y: world.minY), MKMapPoint(x: world.maxX, y: world.minY),
            MKMapPoint(x: world.maxX, y: world.maxY), MKMapPoint(x: world.minX, y: world.maxY),
        ])
        .foregroundStyle(Color(uiColor: .mapWash))
        .mapOverlayLevel(level: .aboveRoads)
    }
}

extension MKMapRect {
    /// Holds all of these with room around them, and never less than a few
    /// streets, so one place isn't shown from a rooftop.
    init(around coordinates: [Coordinate], least metres: Double = 9_000) {
        let points = coordinates.map { MKMapPoint($0.location) }
        guard let first = points.first else {
            self = .world
            return
        }
        var rect = MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() { rect = rect.union(MKMapRect(origin: point, size: MKMapSize(width: 0, height: 0))) }
        let least = metres * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        let across = max(0, least - rect.width) / 2 + rect.width * 0.16, down = max(0, least - rect.height) / 2 + rect.height * 0.16
        self = rect.insetBy(dx: -across, dy: -down)
    }
}

/// Their map, full screen. From afar it has their towns, and a tap goes there;
/// close up it has their places, and one of them opens its photos.
struct PersonMapView: View {
    var content: PersonContent
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition
    @State private var visible: [PersonPlace] = []
    @State private var isNear: Bool
    @State private var chosen: SharedPlace.ID?
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @Namespace private var photos

    private var tint: Tint { Tint(for: content.page.profile.displayName) }

    /// About 130 km from top to bottom: a town and what is around it.
    private static let near = 1.2
    /// More pins than this would cover the map and each other.
    private static let most = 60
    /// Up to this many show as photos, the others as dots.
    private static let mostPhotos = 24

    init(content: PersonContent) {
        self.content = content
        _camera = State(initialValue: .rect(MKMapRect(around: content.dots.map(\.coordinate))))
        _isNear = State(initialValue: content.towns.count <= 1)
        _visible = State(initialValue: content.towns.count <= 1 ? Array(content.places.prefix(Self.most)) : [])
    }

    var body: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            WorldWash()
            if isNear {
                ForEach(visible) { place in
                    if let coordinate = place.facts.coordinate {
                        Annotation(place.facts.name, coordinate: coordinate.location) { pin(place) }
                    }
                }
            } else {
                ForEach(content.towns) { town in
                    Annotation(town.name, coordinate: town.page.town.centre.location) { pin(town) }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .onMapCameraChange(frequency: .onEnd) { look(at: $0.region) }
        .ignoresSafeArea()
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel }
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .sensoryFeedback(Haptic.selection, trigger: chosen)
        // A finger that moves the map down must not close it.
        .interactiveDismissDisabled()
        .presentsProblems()
        // From here the user went to their own map, or to a page in Friends.
        .onChange(of: app.placeToShow) { _, place in if place != nil { dismiss() } }
        .onChange(of: app.social.asked) { _, ask in if ask != nil { dismiss() } }
        .accessibilityIdentifier("person-map-full")
    }

    // MARK: - Over the map

    private var top: some View {
        GlassGroup {
            HStack(spacing: Space.small) {
                GlassCircle("Close", symbol: "xmark") { dismiss() }.accessibilityIdentifier("person-map-close")
                Spacer(minLength: Space.small)
                if content.towns.count > 1 {
                    Menu {
                        Button("Everywhere", systemImage: "globe.asia.australia") { fly(to: .rect(MKMapRect(around: content.dots.map(\.coordinate)))) }
                        ForEach(content.towns) { town in Button(town.name) { fly(to: town) } }
                    } label: {
                        Image(systemName: "list.bullet")
                            .type(.body)
                            .frame(width: Row.target, height: Row.target)
                            .contentShape(.circle)
                            .floatingSurface(in: .circle, isInteractive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Towns")
                    .accessibilityIdentifier("person-map-towns")
                }
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.small)
        // Controls on a map stay the size of a bar's.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// The place picked: its name, how often, and the way to its photos.
    private var panel: some View {
        // Always there, or the map would jump when it comes.
        ZStack(alignment: .bottom) {
            if let place = chosen.flatMap({ id in content.places.first { $0.id == id } }) {
                Button { open(place) } label: {
                    HStack(spacing: Space.row) {
                        PlaceFace(moment: place.photos.first?.moment, facts: place.facts).frame(width: 48)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(place.facts.name).fontWeight(.semibold).lineLimit(2)
                            Facts([Counted.visits(place.place.visitCount), place.facts.area]).type(.sub)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").type(.stamp).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
                    }
                    .padding(Space.row)
                    .contentShape(.rect)
                    .floatingSurface(in: .rect(cornerRadius: Radius.photo), isInteractive: true)
                }
                .buttonStyle(.plain)
                .photoSource(viewing?.front ?? place.photos.first?.id ?? Visit.ID("none"), in: photos)
                .accessibilityElement(children: .combine)
                .accessibilityHint(place.photos.isEmpty ? "Shows the place" : "Opens the photos")
                .accessibilityIdentifier("person-map-place")
                .task(id: place.spot.appleID) { await app.social.lookUp(place.spot.appleID) }
                .fades()
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.small)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .motion(Motion.move, value: chosen)
    }

    // MARK: - Pins

    private func pin(_ town: PersonTown) -> some View {
        let isKnown = content.dots.first { $0.id == town.id.rawValue }?.isKnown == true
        return Button { fly(to: town) } label: {
            PersonDotMark(tint: tint, isKnown: isKnown, placeCount: town.page.placeCount).frame(width: Row.target, height: Row.target).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([town.name, Counted.places(town.page.placeCount), isKnown ? "you have been too" : nil] as [String?]).compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Goes there")
        .accessibilityIdentifier("person-map-town")
    }

    private func pin(_ place: PersonPlace) -> some View {
        let isChosen = place.id == chosen
        return Button { chosen = isChosen ? nil : place.id } label: {
            ZStack {
                if visible.count <= Self.mostPhotos, let photo = place.photos.first {
                    PersonPinPhoto(name: photo.moment.thumbName, side: isChosen ? 44 : 36)
                } else {
                    PersonDotMark(tint: tint, isKnown: false, placeCount: place.place.visitCount)
                }
            }
            .overlay { if isChosen { Circle().stroke(Color.persimmon, lineWidth: 3).padding(-3) } else if place.isKnown { Circle().stroke(.primary, lineWidth: 2).padding(-3) } }
            .frame(width: Row.target + 8, height: Row.target + 8)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .motion(Motion.quick, value: isChosen)
        .accessibilityLabel(([place.facts.name, Counted.visits(place.place.visitCount), place.isKnown ? "you have been too" : nil] as [String?]).compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("person-map-pin")
    }

    // MARK: - Moving

    private func look(at region: MKCoordinateRegion) {
        let isNear = region.span.latitudeDelta < Self.near || content.towns.count <= 1
        let next = isNear ? inside(region) : []
        // The same pins stay as they are.
        if next.map(\.id) != visible.map(\.id) { visible = next }
        if self.isNear != isNear { self.isNear = isNear }
        if !isNear { chosen = nil }
    }

    /// The most visited of the places on screen, and always the one picked.
    private func inside(_ region: MKCoordinateRegion) -> [PersonPlace] {
        let tall = region.span.latitudeDelta * 0.6, wide = region.span.longitudeDelta * 0.6
        let here = content.places.filter { place in
            guard let spot = place.facts.coordinate else { return false }
            return abs(spot.latitude - region.center.latitude) <= tall && abs(spot.longitude - region.center.longitude) <= wide
        }
        guard here.count > Self.most else { return here }
        let ranked = here.sorted { ($1.id == chosen ? 1 : 0, $1.place.visitCount, $0.id.rawValue) < ($0.id == chosen ? 1 : 0, $0.place.visitCount, $1.id.rawValue) }
        return Array(ranked.prefix(Self.most))
    }

    private func fly(to town: PersonTown) {
        let spots = town.places.compactMap(\.facts.coordinate)
        fly(to: .rect(MKMapRect(around: spots.isEmpty ? [town.page.town.centre] : spots)))
    }

    private func fly(to position: MapCameraPosition) {
        chosen = nil
        withAnimation(Motion.gentle(Motion.move)) { camera = position }
    }

    private func open(_ place: PersonPlace) {
        if let first = place.photos.first {
            viewing = PhotoViewing(photos: place.photos, first: first.id)
        } else if !app.showOnMap(place.spot) {
            spotShown = place.spot
        }
    }
}

/// A photo of a place as a round pin.
private struct PersonPinPhoto: View {
    var name: String
    var side: CGFloat
    @Environment(AppModel.self) private var app
    @State private var image: UIImage?

    /// One size for every pin, so a picture is read from its file once.
    private static let decoded: CGFloat = 60

    var body: some View {
        Circle()
            .fill(Color.surfaceRaised)
            .overlay {
                if let image = image ?? app.moments.remembered(name, side: Self.decoded) { Image(uiImage: image).resizable().scaledToFill().fades() }
            }
            .clipShape(.circle)
            .frame(width: side, height: side)
            .overlay { Circle().stroke(Color.ground, lineWidth: 2) }
            .task(id: name) {
                let loaded = await app.moments.thumbnail(named: name, side: Self.decoded)
                if !Task.isCancelled { withAnimation(Motion.fade) { image = loaded } }
            }
    }
}
