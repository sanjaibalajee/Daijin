import DaijinCore
import SwiftUI

/// A recap's picture, once it is made.
struct RecapPicture: Equatable {
    var image: UIImage
    var file: URL
}

/// The picture, what was left out of it, and the system's way to hand it on.
struct SharePage: View {
    var content: RecapPoster.Content
    var picture: RecapPicture?
    /// Photos of private visits, and those among them the user put on the picture.
    var held: [SharePhoto]
    @Binding var chosen: Set<Visit.ID>

    var body: some View {
        VStack(spacing: Space.medium) {
            // An empty sheet holds the place, and the picture fades in over it.
            Color.surfaceRaised
                .aspectRatio(RecapPoster.size.width / RecapPoster.size.height, contentMode: .fit)
                .overlay { if let picture { Image(uiImage: picture.image).resizable().scaledToFit().fades() } }
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .frame(maxHeight: .infinity)
                .accessibilityElement()
                .accessibilityLabel(content.words.joined(separator: ", "))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier(picture == nil ? "recap-poster-loading" : "recap-poster")
            if !held.isEmpty { HeldPhotosButton(photos: held, chosen: $chosen) }
            if let picture {
                ShareLink(item: picture.file, preview: SharePreview(content.title, image: Image(uiImage: picture.image))) {
                    WideLabel("Share")
                }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("recap-share")
                .fades()
            } else {
                // Keeps the picture where it will be once the button is there.
                WideLabel("Share").hidden().accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
