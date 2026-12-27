import DaijinCore
import SwiftUI

/// A visit as one picture for a chat or a story: the photo, upright and with
/// nothing drawn on it, and the words of `VisitPicture` under it. That type has
/// no field for an amount, the day or the address, so none can be drawn.
struct VisitPictureCard: View {
    /// The two shapes other apps show without cutting.
    enum Shape: String, CaseIterable, Identifiable {
        case post, story

        var id: Self { self }
        var name: String { self == .post ? "Post" : "Story" }
        /// In points. Rendered at three times that: 1080 by 1350, and 1080 by 1920.
        var size: CGSize { CGSize(width: 360, height: self == .post ? 450 : 640) }
        /// Story apps lay their own controls over the top and the bottom.
        fileprivate var photoWidth: CGFloat { self == .post ? 243 : 294 }
    }

    var words: VisitPicture
    /// Decoded already: a picture can't wait.
    var photo: UIImage
    var shape: Shape

    var body: some View {
        // A picture doesn't follow the reader's text size or appearance, so it
        // is set in the tokens' own sizes at the standard setting, on white.
        VStack(spacing: Space.medium) {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: shape.photoWidth, height: shape.photoWidth * 4 / 3)
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                .frame(maxWidth: .infinity)
            HStack(alignment: .bottom, spacing: Space.row) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.place).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.65)
                    let facts = [words.had, words.area ?? ""].filter { !$0.isEmpty }
                    if !facts.isEmpty { line(facts.joined(separator: " · ")) }
                    line(words.month)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .bottom, spacing: Space.half) {
                    Text(RecapPoster.signature).font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.gray)
                    Image(.Cat.sit).resizable().scaledToFit().frame(height: 36)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, Space.large)
        .frame(width: shape.size.width, height: shape.size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private static let gray = Color(white: 0.42)

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Self.gray).lineLimit(1).truncationMode(.tail)
    }

    // MARK: - As files

    /// A picture that was made: to look at, and to hand on.
    struct Made {
        var image: UIImage
        var file: URL
    }

    /// Where pictures wait for the share sheet, one folder for each time it is asked for.
    static func folder(_ id: UUID) -> URL {
        .temporaryDirectory.appending(path: "Picture-\(id.uuidString)", directoryHint: .isDirectory)
    }

    /// Draws the picture and writes it where the share sheet can pick it up.
    static func render(_ words: VisitPicture, photo: UIImage, shape: Shape, into folder: URL) -> Made? {
        let renderer = ImageRenderer(content: VisitPictureCard(words: words, photo: photo, shape: shape))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let file = folder.appending(path: "Daijin \(shape.rawValue).png", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        return Made(image: image, file: file)
    }
}
