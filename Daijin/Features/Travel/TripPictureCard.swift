import DaijinCore
import SwiftUI

/// A trip, or two people's photos together, as one white picture for a chat or a story: up to three of its
/// photos, a small map with the way, and the words of `TripPicture`. That type
/// has no field for an amount, a day or a place's name, so none can be drawn.
struct TripPictureCard: View {
    typealias Shape = VisitPictureCard.Shape

    var words: TripPicture
    /// Decoded already: a picture can't wait. The cover first.
    var photos: [UIImage]
    /// Without a connection there is none, and the picture does without.
    var map: GuideMap?
    var shape: Shape

    private static let side: CGFloat = 20
    private static let gutter: CGFloat = 5
    private static let gray = Color(white: 0.42)
    private static var width: CGFloat { VisitPictureCard.Shape.post.size.width - side * 2 }
    /// As tall as a spread of three is at this width.
    private static let photoHeight: CGFloat = 283

    /// The size the map is drawn at.
    static func mapSize(_ shape: Shape) -> CGSize {
        shape == .post ? CGSize(width: 128, height: 113) : CGSize(width: width, height: 132)
    }

    var body: some View {
        // Like a visit's picture: the tokens' own sizes, on white, whatever the reader has set.
        VStack(alignment: .leading, spacing: 14) {
            PhotoCollage(count: photos.count, width: Self.width, gutter: Self.gutter) { index, size, radius in
                Image(uiImage: photos[index])
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: radius, style: .continuous))
            }
            .frame(width: Self.width, height: Self.photoHeight)
            switch shape {
            case .post:
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        lines
                        Spacer(minLength: 0)
                        signature
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    drawnMap
                }
                .frame(height: Self.mapSize(.post).height)
            case .story:
                drawnMap
                HStack(alignment: .bottom, spacing: Space.row) {
                    lines.frame(maxWidth: .infinity, alignment: .leading)
                    signature
                }
            }
        }
        .padding(.horizontal, Self.side)
        .frame(width: shape.size.width, height: shape.size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(words.title).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            line(words.month)
            line(words.counts.joined(separator: " · "))
            if let with = words.with { line(with) }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Self.gray).lineLimit(1).truncationMode(.tail)
    }

    private var signature: some View {
        HStack(alignment: .bottom, spacing: Space.half) {
            Image(.Cat.sit).resizable().scaledToFit().frame(height: 32)
            Text(RecapPoster.signature).font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.gray)
        }
        .fixedSize()
    }

    /// As it came, whole: Apple's name and the word "Legal" are in its bottom corners.
    @ViewBuilder
    private var drawnMap: some View {
        if let map {
            let size = Self.mapSize(shape)
            Image(uiImage: map.image)
                .resizable()
                .frame(width: size.width, height: size.height)
                .overlay {
                    Path { path in path.addLines(map.dots) }
                        .stroke(Color.black, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    ForEach(Array(map.dots.enumerated()), id: \.offset) { _, spot in
                        Circle().fill(.black).frame(width: 8, height: 8).padding(1.5).background(.white, in: .circle).position(spot)
                    }
                }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
        }
    }

    /// Draws the picture and writes it where the share sheet can pick it up.
    static func render(_ words: TripPicture, photos: [UIImage], map: GuideMap?, shape: Shape, into folder: URL) -> VisitPictureCard.Made? {
        let renderer = ImageRenderer(content: TripPictureCard(words: words, photos: photos, map: map, shape: shape))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let file = folder.appending(path: "Daijin trip \(shape.rawValue).png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return VisitPictureCard.Made(image: image, file: file)
    }
}
