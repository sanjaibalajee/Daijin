import DaijinCore
import MapKit
import SwiftUI

// What a journal of cities is made of. These take values and read nothing by
// themselves, so the user's own pages and a friend's look the same.

// MARK: - A city

/// A town as one strip: its name large, a line of facts, and its photos running
/// off the edge. The name opens the town, a photo the viewer.
///
/// It brings the page's margins itself, so it stands in a column that has none.
struct CityStrip<Destination: View>: View {
    var city: CityStripContent
    /// Where the photos grow from.
    var namespace: Namespace.ID
    var onPhoto: (ViewedPhoto) -> Void
    @ViewBuilder var destination: () -> Destination

    /// As many as a strip is ever pushed along. The town's page has them all.
    static var most: Int { 13 }
    private static var height: CGFloat { 236 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            NavigationLink(destination: destination) {
                HStack(spacing: Space.medium) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                            Text(city.name).type(.display)// One word is never broken in two.
                                .shrinksToFit(.display, lines: city.name.contains(" ") ? 2 : 1)
                            Image(systemName: "chevron.right").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
                        }
                        Facts(city.facts).type(.sub)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                    TownStamp(town: city.id, width: 56)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, Space.page)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the town")
            .accessibilityIdentifier("city")
            if !city.photos.isEmpty { photos }
        }
    }

    /// The newest is tall. The rest stand two and two, and one left over is tall again.
    private var photos: some View {
        let shown = Array(city.photos.prefix(Self.most))
        let rest = Array(shown.dropFirst())
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Space.small) {
                if let first = shown.first { photo(first, height: Self.height, radius: Radius.photo) }
                if rest.count < 3 {
                    ForEach(rest) { photo($0, height: Self.height, radius: Radius.photo) }
                } else {
                    ForEach(Array(stride(from: 0, to: rest.count, by: 2)), id: \.self) { index in
                        if index + 1 < rest.count {
                            VStack(spacing: Space.small) {
                                photo(rest[index], height: (Self.height - Space.small) / 2, radius: Radius.thumbnail)
                                photo(rest[index + 1], height: (Self.height - Space.small) / 2, radius: Radius.thumbnail)
                            }
                        } else {
                            photo(rest[index], height: Self.height, radius: Radius.photo)
                        }
                    }
                }
            }
            .frame(height: Self.height)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
    }

    private func photo(_ photo: ViewedPhoto, height: CGFloat, radius: CGFloat) -> some View {
        TravelPhoto(photo: photo, radius: radius, namespace: namespace) { onPhoto(photo) }
            .frame(width: height * 3 / 4, height: height)
    }
}

/// The stamps of some towns in a row, as in a passport. Each opens its town.
struct TownStampRow: View {
    struct Stop: Identifiable, Equatable {
        var id: Town.ID
        var name: String
        var facts: [String] = []
    }

    var towns: [Stop]
    var open: (Town.ID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.medium) {
                ForEach(towns) { town in
                    Button { open(town.id) } label: {
                        VStack(spacing: Space.half) {
                            TownStamp(town: town.id, width: 52).frame(height: 56)
                            Text(town.name).type(.stamp).foregroundStyle(Color.secondaryInk).lineLimit(1)
                        }
                        .frame(minWidth: 60)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(([town.name] + town.facts).joined(separator: ", "))
                    .accessibilityHint("Opens the town")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("town-stamp")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        // Runs from edge to edge of a page that has margins.
        .padding(.horizontal, -Space.page)
    }
}

/// What a strip says of a town.
struct CityStripContent: Identifiable, Hashable {
    /// `Town.ID`
    var id: Town.ID
    var name: String
    /// "3 trips", "9 places", "Dec 2026"
    var facts: [String]
    /// Newest first.
    var photos: [ViewedPhoto] = []
}

/// A photo that opens the viewer, marked as the place it grows out of.
struct TravelPhoto: View {
    var photo: ViewedPhoto
    var radius = Radius.photo
    /// `nil` where the same photo stands on the page a second time.
    var namespace: Namespace.ID?
    var open: () -> Void

    var body: some View {
        let button = Button(action: open) { MomentPhoto(moment: photo.moment, place: photo.place, radius: radius) }
            .buttonStyle(.plain)
        Group {
            if let namespace { button.photoSource(photo.id, in: namespace) } else { button }
        }
        .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
        .accessibilityHint("Opens the photo")
        .accessibilityIdentifier("travel-photo")
    }
}

// MARK: - A trip

/// What a spread says of a trip.
struct TripSpreadContent: Identifiable, Hashable {
    /// `Trip.ID`
    var id: Trip.ID
    /// The user's name for it, or its towns.
    var name: String
    /// "24 – 27 Apr 2026", "4 days", "12 photos"
    var facts: [String]
    /// The cover first. Three are shown.
    var photos: [ViewedPhoto] = []
}

/// A trip as one spread of a journal: a large photo with two beside it, its
/// name and its facts. The whole of it is one thing to press.
struct TripSpread: View {
    var trip: TripSpreadContent
    /// The large photo on the other side, for every second one on a page.
    var isMirrored = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            if !trip.photos.isEmpty {
                PhotoSpread(isMirrored: isMirrored) {
                    ForEach(Array(trip.photos.prefix(PhotoSpread.most).enumerated()), id: \.element.id) { index, photo in
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: index == 0 || trip.photos.count < 3 ? Radius.photo : Radius.thumbnail)
                    }
                }
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.name).type(.title).fixedSize(horizontal: false, vertical: true)
                Facts(trip.facts).type(.sub)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Upright photos laid out as one block as wide as it is given: one alone at
/// two thirds, two side by side, or a large one with two beside it that end where it ends.
struct PhotoSpread: Layout {
    var isMirrored = false
    /// `Space.small`, which a layout, laid out off the main actor, can't ask for.
    var gutter: CGFloat = 8

    static let most = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 353
        return CGSize(width: width, height: frames(subviews.count, in: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (subview, frame) in zip(subviews, frames(subviews.count, in: bounds.width)) {
            let left = isMirrored ? bounds.width - frame.maxX : frame.minX
            subview.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ count: Int, in width: CGFloat) -> [CGRect] {
        func photo(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: width * 4 / 3) }
        switch count {
        case ...0: return []
        case 1: return [photo(0, 0, (width * 2 + gutter) / 3)]
        case 2:
            let half = (width - gutter) / 2
            return [photo(0, 0, half), photo(half + gutter, 0, half)]
        default:
            // The two small ones and the gap between them are as tall as the large one.
            let small = (width - gutter * 1.75) / 3, large = small * 2 + gutter * 0.75
            return [photo(0, 0, large), photo(large + gutter, 0, small), photo(large + gutter, small * 4 / 3 + gutter, small)]
        }
    }
}

// MARK: - A map

/// A dot on a travel map: a place, or a whole town.
struct TravelDot: Identifiable, Hashable {
    var id: String
    var name: String
    var coordinate: Coordinate
    /// Filled, or only a ring: for what two people have in common.
    var isRing = false
}

/// A muted map with a dot for each place and, for a trip, the way from stop to
/// stop. Standing in a page it doesn't move, so the page scrolls over it.
struct TravelMap: View {
    var dots: [TravelDot]
    /// The stops in order. Empty for no line.
    var way: [Coordinate] = []
    /// What VoiceOver says of it: "Map of Goa, 3 places".
    var spoken: String
    /// It can be moved, and its dots are named.
    var isOpen = false
    var onPick: ((TravelDot.ID) -> Void)?

    var body: some View {
        Map(initialPosition: .region(region), interactionModes: isOpen ? [.pan, .zoom] : []) {
            // The whole world's: a trip may cross half of it.
            MapPolygon(points: Self.world).foregroundStyle(Color(uiColor: .mapWash)).mapOverlayLevel(level: .aboveRoads)
            if way.count > 1 {
                MapPolyline(coordinates: way.map(\.location))
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 5]))
            }
            ForEach(dots) { dot in
                Annotation(dot.name, coordinate: dot.coordinate.location, anchor: .center) { mark(dot) }
            }
            .annotationTitles(isOpen ? .automatic : .hidden)
        }
        .leavesTabBarAlone()
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .allowsHitTesting(isOpen)
        // Another place, and it frames all of them again.
        .id(dots)
        .accessibilityElement(children: isOpen ? .contain : .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder
    private func mark(_ dot: TravelDot) -> some View {
        let circle = TravelMark(isRing: dot.isRing)
        if isOpen, let onPick {
            Button { onPick(dot.id) } label: { circle.frame(width: Row.target, height: Row.target).contentShape(.circle) }
                .buttonStyle(.plain)
                .accessibilityLabel(dot.name)
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("travel-dot")
        } else {
            circle
        }
    }

    private static let world: [MKMapPoint] = {
        let all = MKMapRect.world
        return [
            MKMapPoint(x: all.minX, y: all.minY), MKMapPoint(x: all.maxX, y: all.minY),
            MKMapPoint(x: all.maxX, y: all.maxY), MKMapPoint(x: all.minX, y: all.maxY),
        ]
    }()

    /// All the dots with room around them. Three on one street still show the streets.
    private var region: MKCoordinateRegion {
        let points = dots.map { MKMapPoint($0.coordinate.location) }
        guard let first = points.first else { return MKCoordinateRegion(.world) }
        let all = points.reduce(MKMapRect(origin: first, size: MKMapSize())) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        let least = 2_400 * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        let width = max(all.width * 1.5, least), height = max(all.height * 1.6, least)
        return MKCoordinateRegion(MKMapRect(x: all.midX - width / 2, y: all.midY - height / 2, width: width, height: height))
    }
}

/// A dot in ink with a rim of the page around it, or a ring.
private struct TravelMark: View {
    var isRing: Bool

    var body: some View {
        Circle()
            .fill(isRing ? Color.ground : Color.primary)
            .frame(width: 12, height: 12)
            .overlay { if isRing { Circle().strokeBorder(Color.primary, lineWidth: 3) } }
            .padding(2)
            .background(Color.ground, in: .circle)
    }
}

/// The same map over the whole screen, with the names of its dots.
struct OpenTravelMap: View {
    var map: TravelMap
    @Environment(\.dismiss) private var dismiss

    init(_ map: TravelMap) {
        self.map = map
        self.map.isOpen = true
    }

    var body: some View {
        map
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                GlassCircle("Close", symbol: "xmark") { dismiss() }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.small)
                    .accessibilityIdentifier("travel-map-close")
            }
            .accessibilityAction(.escape) { dismiss() }
    }
}

/// A map standing in a page from edge to edge. Pressed, it opens over the screen.
struct TravelMapBand: View {
    var map: TravelMap
    var height: CGFloat = 260
    /// Follows a place picked on the open map, once that has closed.
    var onPick: ((TravelDot.ID) -> Void)?
    @State private var isOpen = false
    @State private var picked: TravelDot.ID?

    var body: some View {
        Button { isOpen = true } label: { map.frame(height: height).contentShape(.rect) }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(map.spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the map")
            .accessibilityIdentifier("travel-map")
            .fullScreenCover(isPresented: $isOpen) {
                if let picked { onPick?(picked) }
                picked = nil
            } content: {
                OpenTravelMap(opened)
            }
            #if DEBUG
            .task { if TravelDebug.takesMap() { isOpen = true } }
            #endif
    }

    private var opened: TravelMap {
        var map = map
        if onPick != nil {
            map.onPick = { id in
                picked = id
                isOpen = false
            }
        }
        return map
    }
}
