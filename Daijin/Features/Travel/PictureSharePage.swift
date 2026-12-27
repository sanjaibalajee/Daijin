import SwiftUI

/// A picture in one of two shapes, seen whole before it goes anywhere, and the
/// button that hands it on. The page that owns it draws it.
struct PictureSharePage<Options: View>: View {
    var title: String
    /// Every word on it, for VoiceOver.
    var spoken: [String]
    /// Starts the identifiers of what is on the page.
    var name: String
    @Binding var shape: VisitPictureCard.Shape
    /// `nil` while it is drawn.
    var made: VisitPictureCard.Made?
    /// The one on screen meanwhile.
    var last: VisitPictureCard.Made?
    /// Why there is no picture.
    var failure: String?
    @ViewBuilder var options: Options
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.medium) {
                Picker("Shape", selection: $shape) {
                    ForEach(VisitPictureCard.Shape.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("\(name)-shape")
                options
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
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("\(name)-share-close")
                }
            }
        }
        .presentationDetents([.large])
        .sensoryFeedback(Haptic.selection, trigger: shape)
    }

    @ViewBuilder
    private var picture: some View {
        if let failure {
            CatNote(failure, .tornPhoto).accessibilityIdentifier("\(name)-share-failed")
        } else {
            Color.surfaceRaised
                .aspectRatio(shape.size.width / shape.size.height, contentMode: .fit)
                .overlay { if let image = (made ?? last)?.image { Image(uiImage: image).resizable().scaledToFit().fades() } }
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                // The picture is white. On a white page a hairline says where it ends.
                .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
                .motion(Motion.move, value: shape)
                .accessibilityElement()
                .accessibilityLabel((spoken + [RecapPoster.signature]).joined(separator: ", "))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier(made == nil ? "\(name)-picture-loading" : "\(name)-picture")
        }
    }

    @ViewBuilder
    private var action: some View {
        if let made, failure == nil {
            ShareLink(item: made.file, preview: SharePreview(title, image: Image(uiImage: made.image))) { WideLabel("Share") }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("\(name)-send")
        } else {
            // Keeps the picture where it will be once the button is there.
            WideLabel("Share").hidden().accessibilityHidden(true)
        }
    }
}
