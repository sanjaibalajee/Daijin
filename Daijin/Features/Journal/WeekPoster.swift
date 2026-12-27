import DaijinCore
import SwiftUI

/// The week as one picture: its photos with the place and the day under each,
/// on white. What it is made from has no field for an amount.
struct WeekPoster: View {
    struct Content: Equatable {
        struct Photo: Equatable {
            var moment: Moment
            var place: String
            /// "Monday", or "Mon" where the photos are small.
            var day: String
        }

        /// "7 – 13 December"
        var title: String
        /// Oldest first.
        var photos: [Photo]

        /// More would be too small to see. Then as many, spread over the week.
        static let most = 16

        init(_ sheet: WeekSheet, puttingBack chosen: Set<Visit.ID>) {
            title = sheet.days
            let all = sheet.shared(puttingBack: chosen)
            let kept = all.count <= Self.most ? all : (0..<Self.most).map { all[$0 * all.count / Self.most] }
            photos = kept.map {
                Photo(moment: $0.moment, place: $0.place ?? "", day: $0.shownStart.formatted(.dateTime.weekday(kept.count > 9 ? .abbreviated : .wide)))
            }
        }

        var columns: Int {
            switch photos.count {
            case ...4: 2
            case ...9: 3
            default: 4
            }
        }

        /// Every word on the picture, for VoiceOver.
        var words: [String] { [title] + photos.map { "\($0.place) \($0.day)" } + [RecapPoster.signature] }
    }

    var content: Content
    /// The photos decoded, in the same order. Drawn at once: a picture can't wait.
    var pictures: [UIImage]

    private static let width: CGFloat = 360
    private static let gutter: CGFloat = 8
    private static let gray = Color(white: 0.42)

    private var side: CGFloat {
        (Self.width - Space.large * 2 - Self.gutter * CGFloat(content.columns - 1)) / CGFloat(content.columns)
    }

    var body: some View {
        // A picture doesn't follow the reader's text size or appearance, so it
        // is set in the tokens' own sizes at the standard setting, on white.
        VStack(alignment: .leading, spacing: Space.medium) {
            Text(content.title).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.65)
            Grid(alignment: .topLeading, horizontalSpacing: Self.gutter, verticalSpacing: Space.row) {
                ForEach(Array(stride(from: 0, to: pictures.count, by: content.columns)), id: \.self) { start in
                    GridRow {
                        ForEach(start..<min(start + content.columns, pictures.count), id: \.self) { cell($0) }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .lastTextBaseline, spacing: Space.half) {
                Spacer(minLength: 0)
                Text(RecapPoster.signature).font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.gray)
                Image(.Cat.sit).resizable().scaledToFit().frame(height: 36)
            }
        }
        .padding(Space.large)
        // As tall as its rows, and never flatter than a post.
        .frame(width: Self.width)
        .frame(minHeight: 450)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func cell(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(uiImage: pictures[index])
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side * 4 / 3)
                .clipShape(.rect(cornerRadius: Radius.thumbnail, style: .continuous))
                .padding(.bottom, Space.half)
            // Four to a row leave no room for a name.
            if content.columns < 4 {
                Text(content.photos[index].place).font(.system(size: 13, weight: .semibold)).lineLimit(2)
            }
            Text(content.photos[index].day).font(.system(size: 13)).foregroundStyle(Self.gray).lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
    }

    /// Draws the picture, and writes it where the share sheet can pick it up.
    static func render(_ content: Content, moments: MomentFiles, into folder: URL) async -> VisitPictureCard.Made? {
        var content = content, pictures: [UIImage] = [], drawn: [Content.Photo] = []
        for photo in content.photos {
            // One whose file is gone leaves no hole.
            guard let picture = await moments.photo(of: photo.moment, side: 280) else { continue }
            pictures.append(picture)
            drawn.append(photo)
        }
        content.photos = drawn
        guard !pictures.isEmpty, !Task.isCancelled else { return nil }
        let renderer = ImageRenderer(content: WeekPoster(content: content, pictures: pictures))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let file = folder.appending(path: "Daijin week.png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return VisitPictureCard.Made(image: image, file: file)
    }
}
