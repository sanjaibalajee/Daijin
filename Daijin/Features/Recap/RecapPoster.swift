import DaijinCore
import SwiftUI

/// The month, or the year, as one picture to share: its photos and its counts. There is no
/// place on it for an amount, and nothing it is made from holds one.
struct RecapPoster: View {
    struct Content: Equatable {
        /// "December 2026"
        var title: String
        /// "9 visits · 6 places · 3 new"
        var counts: String
        /// Newest first, six at most. In a grid as many as it holds, oldest first.
        var photos: [Moment]
        /// Many small photos in whole rows instead of the collage.
        var grid: Grid?
        /// The cat sits beside the counts.
        var hasCat = false

        /// Every word on the picture, for VoiceOver.
        var words: [String] { [title, counts, RecapPoster.signature] }
    }

    /// Whole rows of upright photos, as many as there are photos to fill.
    struct Grid: Equatable {
        var columns: Int
        var rows: Int
        var count: Int { columns * rows }

        private static let all = [(8, 5), (6, 4), (5, 3), (4, 3), (4, 2), (3, 2)].map { Grid(columns: $0.0, rows: $0.1) }

        init(columns: Int, rows: Int) {
            self.columns = columns
            self.rows = rows
        }

        /// The fullest that so many photos fill. `nil` for a handful.
        init?(fitting count: Int) {
            guard let grid = Self.all.first(where: { $0.count <= count }) else { return nil }
            self = grid
        }
    }

    var content: Content
    /// The photos decoded, in the same order. Drawn at once: a picture can't wait.
    var pictures: [UIImage]

    /// In points. Rendered at three times that: 1080 by 1350, four to five.
    static let size = CGSize(width: 360, height: 450)
    static let signature = "Daijin"
    private static let margin: CGFloat = 24
    private static var inner: CGFloat { size.width - margin * 2 }

    var body: some View {
        // A picture doesn't follow the reader's text size or appearance, so it
        // is set in the tokens' own sizes at the standard setting, on white.
        VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.4)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: Space.medium)
            if pictures.isEmpty {
                Image(.Cat.sit).resizable().scaledToFit().frame(width: 132).frame(maxWidth: .infinity)
            } else if let grid = content.grid, pictures.count == grid.count {
                photos(in: grid)
            } else {
                PhotoCollage(count: pictures.count, width: Self.inner, gutter: 6) { index, size, radius in
                    // Upright, three to four, like every photo in Daijin.
                    Image(uiImage: pictures[index])
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipShape(.rect(cornerRadius: radius, style: .continuous))
                }
            }
            Spacer(minLength: Space.medium)
            HStack(alignment: .lastTextBaseline, spacing: Space.small) {
                Text(content.counts)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: Space.small)
                Text(Self.signature)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(white: 0.42))
                if content.hasCat, !pictures.isEmpty { Image(.Cat.sit).resizable().scaledToFit().frame(height: 40) }
            }
        }
        .padding(Self.margin)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    /// As large as fits both ways.
    private func photos(in grid: Grid) -> some View {
        let gutter: CGFloat = 6, tallest: CGFloat = 284
        let byWidth = (Self.inner - gutter * CGFloat(grid.columns - 1)) / CGFloat(grid.columns)
        let byHeight = (tallest - gutter * CGFloat(grid.rows - 1)) / CGFloat(grid.rows) * 3 / 4
        let side = min(byWidth, byHeight)
        return VStack(spacing: gutter) {
            ForEach(0..<grid.rows, id: \.self) { row in
                HStack(spacing: gutter) {
                    ForEach(0..<grid.columns, id: \.self) { column in
                        Image(uiImage: pictures[row * grid.columns + column])
                            .resizable()
                            .scaledToFill()
                            .frame(width: side, height: side * 4 / 3)
                            .clipShape(.rect(cornerRadius: min(Radius.thumbnail, side / 8), style: .continuous))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Where the picture waits for the share sheet. Emptied when the recap closes.
    private static var folder: URL { .temporaryDirectory.appending(path: "Recap", directoryHint: .isDirectory) }

    /// Takes the picture off the disk again. Whoever it was shared with has their own copy.
    static func discard() { try? FileManager.default.removeItem(at: folder) }

    /// Draws the picture, and writes it where the share sheet can pick it up.
    static func render(_ content: Content, moments: MomentFiles) async -> (image: UIImage, file: URL)? {
        var pictures: [UIImage] = []
        // Forty large pictures would only cost memory.
        let side: CGFloat = content.grid == nil ? 280 : 150
        for moment in content.photos {
            if let picture = await moments.photo(of: moment, side: side) { pictures.append(picture) }
        }
        let renderer = ImageRenderer(content: RecapPoster(content: content, pictures: pictures))
        renderer.scale = 3
        renderer.isOpaque = true
        // Closed meanwhile: a file written now would have nobody to remove it.
        guard let image = renderer.uiImage, let data = image.pngData(), !Task.isCancelled else { return nil }
        let file = folder.appending(path: "Daijin \(content.title).png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return (image, file)
    }
}

/// A month's photos put together, all of them upright: one stands alone, two
/// stand side by side, three to five are one large and two small, six and more
/// are two rows of three. As wide as it is told to be, except for a single photo.
struct PhotoCollage<Photo: View>: View {
    var count: Int
    var width: CGFloat
    var gutter: CGFloat
    /// Draws the photo with this index at this size and corner radius.
    @ViewBuilder var photo: (Int, CGSize, CGFloat) -> Photo

    var body: some View {
        switch count {
        case ...0:
            EmptyView()
        case 1:
            cell(0, (width * 2 + gutter) / 3, Radius.photo)
        case 2:
            HStack(spacing: gutter) {
                ForEach(0..<2, id: \.self) { cell($0, (width - gutter) / 2, 16) }
            }
        case 3...5:
            // The two small ones and the gap between them are as tall as the large one.
            let small = (width - gutter * 1.75) / 3
            HStack(alignment: .top, spacing: gutter) {
                cell(0, small * 2 + gutter * 0.75, 16)
                VStack(spacing: gutter) {
                    cell(1, small, Radius.thumbnail)
                    cell(2, small, Radius.thumbnail)
                }
            }
        default:
            VStack(spacing: gutter) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gutter) {
                        ForEach(0..<3, id: \.self) { cell(row * 3 + $0, (width - gutter * 2) / 3, Radius.thumbnail) }
                    }
                }
            }
        }
    }

    private func cell(_ index: Int, _ width: CGFloat, _ radius: CGFloat) -> Photo {
        photo(index, CGSize(width: width, height: width * 4 / 3), radius)
    }
}
