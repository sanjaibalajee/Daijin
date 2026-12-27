import DaijinCore
import MapKit
import SwiftUI

/// Some days away as one spread: the name large, its days, and up to three
/// photos, one large with two small beside it.
struct PersonTripSpread: View {
    var trip: PersonTrip
    var photos: Namespace.ID
    var open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let shown = Array(trip.photos.prefix(3))
        Button(action: open) {
            VStack(alignment: .leading, spacing: Space.small) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(trip.trip.name).type(.display).shrinksToFit(.display, lines: 2)
                    Facts(trip.facts).type(.sub)
                    if trip.hasMe { Text("You were there too").font(TextRole.sub.font).fontWeight(.semibold) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !shown.isEmpty {
                    SpreadLayout(gap: Space.small) {
                        ForEach(shown) { photo in
                            MomentPhoto(moment: photo.moment, place: photo.place, radius: photo.id == shown[0].id ? Radius.photo : shown.count == 3 ? Radius.thumbnail : Radius.photo)
                                .photoSource(photo.id, in: photos)
                        }
                    }
                }
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([trip.trip.name] + trip.facts + (trip.hasMe ? ["you were there too"] : [])).joined(separator: ", "))
        .accessibilityHint("Opens the trip")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("person-trip")
        .task(id: trip.id) { for visit in trip.visits.prefix(6) { await app.social.lookUp(visit.spot.appleID) } }
    }
}

/// Up to three upright photos that end on one line: one alone, two of a size,
/// or a large one with two half as high beside it.
struct SpreadLayout: Layout {
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews.count).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews.count)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ count: Int) -> [CGRect] {
        func upright(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: y, width: max(0, width), height: max(0, width * 4 / 3)) }
        switch count {
        case 0: return []
        case 1: return [upright(0, 0, width)]
        case 2:
            let one = (width - gap) / 2
            return [upright(0, 0, one), upright(one + gap, 0, one)]
        default:
            // Two small photos and the gap between them are as high as the large one.
            let large = (width - gap * 5 / 8) / 1.5, small = width - gap - large
            return [upright(0, 0, large), upright(large + gap, 0, small), upright(large + gap, small * 4 / 3 + gap, small)]
        }
    }
}

/// A trip by itself: the way on the map, then day by day in the order it went.
struct PersonTripPage: View {
    var trip: PersonTrip
    var isMe: Bool
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @Namespace private var photos

    /// A day's name, or something that happened on it.
    private enum Line: Identifiable {
        case day(Date, String)
        case part(PersonPart)

        var id: String {
            switch self {
            case .day(let date, _): "day.\(date.timeIntervalSinceReferenceDate)"
            case .part(let part): part.id
            }
        }
    }

    var body: some View {
        let lines = lines
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.medium) {
                    PersonWayMap(spots: trip.visits.compactMap(\.facts.coordinate), isWay: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.trip.name).type(.display).shrinksToFit(.display, lines: 2)
                            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("person-trip-name")
                        Facts(trip.facts).type(.sub)
                        if trip.hasMe { Text("You were there too").font(TextRole.sub.font).fontWeight(.semibold) }
                    }
                }
                .padding(.bottom, Space.medium)
                .inPage()
                ForEach(lines) { line in
                    row(line).inPage()
                }
            }
            .padding(.vertical, Space.small)
        }
        .followsPhotoViewer(viewing) { photo in
            lines.first { if case .part(let part) = $0 { part.photos.contains { $0.id == photo } } else { false } }?.id ?? ""
        }
        .background(Color.ground)
        .navigationTitle(trip.trip.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
    }

    private var lines: [Line] {
        trip.days.flatMap { day -> [Line] in [.day(day.id, day.title)] + PersonPart.rows(of: day.visits).map(Line.part) }
    }

    @ViewBuilder
    private func row(_ line: Line) -> some View {
        switch line {
        case .day(_, let title):
            Text(title)
                .type(.title)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.row)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("person-trip-day")
        case .part(let part):
            PersonPartView(part: part, isMe: isMe, photos: photos) { viewing = PhotoViewing(photos: trip.photos, first: $0) } show: { spot in
                if !app.showOnMap(spot) { spotShown = spot }
            }
        }
    }
}

/// A few places on a muted map that stands still, with the way between them when it was one.
struct PersonWayMap: View {
    var spots: [Coordinate]
    var isWay = false

    var body: some View {
        if !spots.isEmpty {
            Map(initialPosition: .rect(MKMapRect(around: spots, least: 1_500)), interactionModes: []) {
                WorldWash()
                if isWay, spots.count > 1 {
                    MapPolyline(coordinates: spots.map(\.location))
                        .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 5]))
                }
                ForEach(Array(Set(spots)), id: \.self) { spot in
                    Annotation("", coordinate: spot.location) { PersonDotMark(isKnown: false, placeCount: 1) }
                }
            }
            .leavesTabBarAlone()
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            // Drawn again when Apple's answers bring more of the places.
            .id(spots.count)
            .allowsHitTesting(false)
            .frame(height: 240)
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            .accessibilityHidden(true)
        }
    }
}
