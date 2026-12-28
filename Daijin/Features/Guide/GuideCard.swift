import DaijinCore
import MapKit
import SwiftUI

/// A guide as one white picture: a small map with a numbered dot for each
/// place, and under it the places by number. It is drawn from a `Guide`, which
/// has no field for an amount, so none can be on it.
struct GuideCard: View {
    typealias Shape = VisitPictureCard.Shape

    var guide: Guide
    var map: GuideMap
    /// By the stop's number. A place without one shows its name alone.
    var photos: [Int: UIImage]
    var shape: Shape

    var body: some View {
        let measures = Measures(shape: shape, stops: guide.stops.count)
        // Like a visit's picture: the tokens' own sizes, on white, whatever the reader has set.
        VStack(alignment: .leading, spacing: Measures.space) {
            HStack(alignment: .bottom, spacing: Space.half) {
                Text(guide.title)
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(RecapPoster.signature).font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.gray).fixedSize()
                Image(.Cat.sit).resizable().scaledToFit().frame(height: Measures.title)
            }
            .frame(height: Measures.title)
            drawnMap(measures.map)
            VStack(alignment: .leading, spacing: measures.gap) {
                ForEach(guide.stops) { line($0, height: measures.row) }
            }
        }
        .padding(.horizontal, Measures.side)
        .frame(width: shape.size.width, height: shape.size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    /// As it came, whole: Apple's name and the word "Legal" are in its bottom
    /// corners, where no dot goes.
    private func drawnMap(_ size: CGSize) -> some View {
        Image(uiImage: map.image)
            .resizable()
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                ForEach(Array(zip(guide.stops, map.dots)), id: \.0.id) { stop, spot in
                    dot(stop.number)
                        .background(Circle().fill(.white).padding(-1.5))
                        .position(spot)
                }
            }
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
    }

    private func dot(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: GuideMap.dot, height: GuideMap.dot)
            .background(.black, in: .circle)
    }

    private func line(_ stop: Guide.Stop, height: CGFloat) -> some View {
        HStack(spacing: Space.row) {
            dot(stop.number)
            if !photos.isEmpty {
                ZStack {
                    if let photo = photos[stop.number] {
                        Image(uiImage: photo).resizable().scaledToFill()
                    }
                }
                .frame(width: height * 3 / 4, height: height)
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(stop.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.87)
                if !stop.facts.isEmpty {
                    Text(stop.facts.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Self.gray).lineLimit(1)
                }
            }
        }
        .frame(height: height)
    }

    private static let gray = Color(white: 0.42)

    /// How the room is shared: the places take what they need to be read, and
    /// the map has the rest.
    struct Measures {
        static let title: CGFloat = 36
        static let space: CGFloat = 12
        static let side: CGFloat = 20

        var row: CGFloat
        var gap: CGFloat
        var map: CGSize

        init(shape: Shape, stops: Int) {
            let isPost = shape == .post
            // Story apps lay their own controls over the top and the bottom.
            let edge: CGFloat = isPost ? 20 : 60
            row = switch stops {
            case ...3: isPost ? 48 : 68
            case 4: isPost ? 44 : 60
            case 5: isPost ? 38 : 50
            default: isPost ? 36 : 44
            }
            gap = isPost ? 4 : 8
            let rows = CGFloat(stops) * row + CGFloat(max(0, stops - 1)) * gap
            map = CGSize(width: shape.size.width - 2 * Self.side, height: shape.size.height - 2 * edge - Self.title - 2 * Self.space - rows)
        }
    }

    /// Draws the picture and writes it where the share sheet can pick it up.
    static func render(_ guide: Guide, map: GuideMap, photos: [Int: UIImage], shape: Shape, into folder: URL) -> VisitPictureCard.Made? {
        let renderer = ImageRenderer(content: GuideCard(guide: guide, map: map, photos: photos, shape: shape))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let file = folder.appending(path: "Daijin guide \(shape.rawValue).png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return VisitPictureCard.Made(image: image, file: file)
    }
}

/// The muted map of a guide, and where on it the numbered dots go.
struct GuideMap: Sendable {
    var image: UIImage
    /// One for each place, in their order.
    var dots: [CGPoint]

    nonisolated static let dot: CGFloat = 20
    /// From the map's edge to the middle of a dot, at the least.
    private nonisolated static let inset: CGFloat = 14
    /// The strip along the bottom that belongs to Apple's name and "Legal".
    private nonisolated static let credit: CGFloat = 24
    /// Three places on one street still show the streets around them.
    private nonisolated static let narrowest: Double = 700

    /// White, and as sharp as the picture, whatever the iPhone is set to.
    private static let light = UITraitCollection {
        $0.userInterfaceStyle = .light
        $0.displayScale = 3
    }

    /// - Parameter gap: How far apart the dots are kept, so that their numbers can be read. 0 leaves them where they are.
    nonisolated static func draw(_ places: [Coordinate], size: CGSize, gap: CGFloat = dot + 3) async throws -> GuideMap {
        let spots = places.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        let room = CGRect(
            x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset - credit
        )
        let options = MKMapSnapshotter.Options()
        options.mapRect = frame(of: spots, in: room, size: size)
        options.size = size
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = look
        options.traitCollection = await light
        let snapshot = try await MKMapSnapshotter(options: options).start()
        let dots = spots.map { snapshot.point(for: $0.coordinate) }
        return GuideMap(image: snapshot.image, dots: gap > 0 ? DotSpread.apart(dots, by: gap, in: room) : dots)
    }

    /// The part of the world whose places all lie in `room`, a part of the picture.
    private nonisolated static func frame(of spots: [MKMapPoint], in room: CGRect, size: CGSize) -> MKMapRect {
        let xs = spots.map(\.x), ys = spots.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .world }
        let middle = MKMapPoint(x: (left + right) / 2, y: (top + bottom) / 2)
        let least = narrowest * MKMapPointsPerMeterAtLatitude(middle.coordinate.latitude)
        let scale = max((right - left) / room.width, (bottom - top) / room.height, least / room.width)
        return MKMapRect(
            x: middle.x - room.midX * scale, y: middle.y - room.midY * scale, width: size.width * scale, height: size.height * scale
        )
    }
}
