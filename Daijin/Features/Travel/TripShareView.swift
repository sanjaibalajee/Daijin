import DaijinCore
import SwiftUI

/// A trip as a picture, in one of two shapes, and the button that hands it on.
/// Who was there is on it only when the user switches that on. What is "Only
/// me" stays off it and off its map, except a cover, which the user sees here
/// before anybody else does.
struct TripShareView: View {
    var story: TripStory
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var shape = TripPictureCard.Shape.post
    @State private var hasNames = false
    @State private var photos: [UIImage] = []
    @State private var maps: [TripPictureCard.Shape: GuideMap] = [:]
    @State private var made: [Key: VisitPictureCard.Made] = [:]
    /// The one on screen while the next is drawn.
    @State private var last: VisitPictureCard.Made?
    /// Why there is no picture.
    @State private var failure: String?
    @State private var folder = VisitPictureCard.folder(UUID())

    private struct Key: Hashable {
        var shape: TripPictureCard.Shape
        var hasNames: Bool
    }

    private var key: Key { Key(shape: shape, hasNames: hasNames) }
    private var words: TripPicture { TripPicture(story, with: hasNames ? story.company : [], calendar: app.calendar) }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.medium) {
                Picker("Shape", selection: $shape) {
                    ForEach(TripPictureCard.Shape.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("trip-shape")
                if !story.company.isEmpty {
                    Toggle("Who was there", isOn: $hasNames)
                        .tint(Color.secondaryInk)
                        .frame(minHeight: Row.target)
                        .accessibilityHint("Puts the names on the picture")
                        .accessibilityIdentifier("trip-names")
                }
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Color.ground)
            .bottomAction { action }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("trip-share-close")
                }
            }
        }
        .presentationDetents([.large])
        .task(id: key) { await draw() }
        .sensoryFeedback(Haptic.selection, trigger: shape)
        // Whoever it was shared with has their own copy.
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    @ViewBuilder
    private var picture: some View {
        if let failure {
            CatNote(failure, .tornPhoto).accessibilityIdentifier("trip-share-failed")
        } else {
            Color.surfaceRaised
                .aspectRatio(shape.size.width / shape.size.height, contentMode: .fit)
                .overlay { if let image = (made[key] ?? last)?.image { Image(uiImage: image).resizable().scaledToFit().fades() } }
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                // The picture is white. On a white page a hairline says where it ends.
                .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
                .motion(Motion.move, value: shape)
                .accessibilityElement()
                .accessibilityLabel((words.words + [RecapPoster.signature]).joined(separator: ", "))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier(made[key] == nil ? "trip-picture-loading" : "trip-picture")
        }
    }

    @ViewBuilder
    private var action: some View {
        if let picture = made[key], failure == nil {
            ShareLink(item: picture.file, preview: SharePreview(words.title, image: Image(uiImage: picture.image))) { WideLabel("Share") }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("trip-send")
        } else {
            // Keeps the picture where it will be once the button is there.
            WideLabel("Share").hidden().accessibilityHidden(true)
        }
    }

    // MARK: - Making it

    /// Each place friends may know of once, in the order of the way.
    private var spots: [Coordinate] {
        var seen: Set<Place.ID> = []
        return story.entries.compactMap { entry in
            guard entry.row.visit.audience == .friends, let place = entry.row.place, seen.insert(place.id).inserted else { return nil }
            return place.coordinate
        }
    }

    private func draw() async {
        let key = key, words = words
        guard made[key] == nil else { return last = made[key] }
        if photos.isEmpty {
            var found: [UIImage] = []
            for row in story.highlights(PhotoSpread.most, onlyShared: true) {
                // As sharp as the largest of them is drawn.
                if let moment = row.visit.moment, let photo = await app.moments.photo(of: moment, side: 900 / displayScale) { found.append(photo) }
            }
            guard !Task.isCancelled else { return }
            photos = found
        }
        guard !photos.isEmpty else {
            failure = "The picture couldn’t be made"
            return
        }
        if maps[key.shape] == nil, !spots.isEmpty {
            // Nothing is numbered here, so the dots stay where they are.
            maps[key.shape] = try? await GuideMap.draw(spots, size: TripPictureCard.mapSize(key.shape), gap: 0)
        }
        // Closed meanwhile: a file written now would have nobody to remove it.
        guard !Task.isCancelled else { return }
        let into = folder.appending(path: key.hasNames ? "with names" : "plain", directoryHint: .isDirectory)
        guard let picture = TripPictureCard.render(words, photos: photos, map: maps[key.shape], shape: key.shape, into: into) else {
            failure = "The picture couldn’t be made"
            return
        }
        withAnimation(Motion.fade) {
            made[key] = picture
            last = picture
        }
    }
}
