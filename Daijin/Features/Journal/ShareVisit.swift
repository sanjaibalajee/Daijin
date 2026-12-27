import DaijinCore
import SwiftUI

/// Makes a picture of one of the user's own visits and hands it on. Nothing
/// leaves before the user has seen the picture. It works for an "Only me"
/// visit too: that keeps it from friends, not from the user's own hands.
///
/// For any screen with a visit that has a photo. Not for a friend's.
struct ShareVisitButton: View {
    enum Look {
        /// A row on a page.
        case row
        /// A round control over a photo or a map.
        case floating
    }

    var visitID: Visit.ID
    var look = Look.row
    @State private var sharing: VisitRef?

    var body: some View {
        Button { sharing = VisitRef(id: visitID) } label: {
            switch look {
            case .row: ActionRow(symbol: "square.and.arrow.up", title: "Share a picture")
            case .floating:
                Image(systemName: "square.and.arrow.up")
                    .type(.body)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.circle)
                    .floatingSurface(in: .circle, isInteractive: true)
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Share a picture")
        .accessibilityIdentifier("visit-share")
        .shareVisitSheet($sharing)
    }
}

extension View {
    /// The same from a menu, which can't open a sheet itself.
    func shareVisitSheet(_ visit: Binding<VisitRef?>) -> some View {
        sheet(item: visit) { ShareVisitView(visitID: $0.id) }
    }
}

/// The picture as it will be, in one of two shapes, and the button that hands it on.
struct ShareVisitView: View {
    var visitID: Visit.ID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var shape = VisitPictureCard.Shape.post
    @State private var words: VisitPicture?
    @State private var made: [VisitPictureCard.Shape: VisitPictureCard.Made] = [:]
    /// Why there is no picture.
    @State private var failure: String?
    @Environment(\.displayScale) private var displayScale
    @State private var folder = VisitPictureCard.folder(UUID())

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.medium) {
                Picker("Shape", selection: $shape) {
                    ForEach(VisitPictureCard.Shape.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("share-shape")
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
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("share-close")
                }
            }
        }
        .presentationDetents([.large])
        .task { await make() }
        .sensoryFeedback(Haptic.selection, trigger: shape)
        // Whoever it was shared with has their own copy.
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    @ViewBuilder
    private var picture: some View {
        if let failure {
            CatNote(failure, .tornPhoto).accessibilityIdentifier("share-failed")
        } else {
            Color.surfaceRaised
                .aspectRatio(shape.size.width / shape.size.height, contentMode: .fit)
                .overlay { if let image = made[shape]?.image { Image(uiImage: image).resizable().scaledToFit().fades() } }
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                // The picture is white. On a white page a hairline says where it ends.
                .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
                .motion(Motion.move, value: shape)
                .accessibilityElement()
                .accessibilityLabel(((words?.words ?? []) + [RecapPoster.signature]).joined(separator: ", "))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier(made[shape] == nil ? "share-picture-loading" : "share-picture")
        }
    }

    @ViewBuilder
    private var action: some View {
        if let picture = made[shape] {
            ShareLink(item: picture.file, preview: SharePreview(words?.place ?? RecapPoster.signature, image: Image(uiImage: picture.image))) {
                WideLabel("Share")
            }
            .prominentAction()
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("share-send")
        } else {
            // Keeps the picture where it will be once the button is there.
            WideLabel("Share").hidden().accessibilityHidden(true)
        }
    }

    private static let notMade = "The picture couldn’t be made"

    private func make() async {
        guard made.isEmpty, let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            guard let visit = try await journal.visit(visitID), !visit.isDeleted, let moment = visit.moment else {
                failure = Self.notMade
                return
            }
            let places = try await journal.places()
            guard let place = places.first(where: { $0.id == visit.placeID }) else {
                // Without one there is nothing to say under the photo but the month.
                failure = "Choose the place of this visit first"
                return
            }
            let said = VisitPicture(
                place: place, note: visit.note, area: AreaFinder(catalogue: app.catalogue, places: places).area(of: place),
                startedAt: visit.startedAt, calendar: app.calendar
            )
            words = said
            // As sharp as the largest picture draws it.
            guard let photo = await app.moments.photo(of: moment, side: 1_260 / displayScale) else {
                failure = Self.notMade
                return
            }
            for shape in VisitPictureCard.Shape.allCases {
                // Closed meanwhile: a file written now would have nobody to remove it.
                guard !Task.isCancelled else { return }
                guard let picture = VisitPictureCard.render(said, photo: photo, shape: shape, into: folder) else {
                    failure = Self.notMade
                    return
                }
                withAnimation(Motion.fade) { made[shape] = picture }
                await Task.yield()
            }
        } catch is CancellationError {
            return
        } catch {
            failure = Self.notMade
        }
    }
}
