import DaijinCore
import SwiftUI

/// The picture, and the system's way to hand it on.
struct SharePage: View {
    var content: RecapPoster.Content
    var poster: UIImage?
    var file: URL?

    var body: some View {
        VStack(spacing: Space.large) {
            // An empty sheet holds the place, and the picture fades in over it.
            Color.surfaceRaised
                .aspectRatio(RecapPoster.size.width / RecapPoster.size.height, contentMode: .fit)
                .overlay { if let poster { Image(uiImage: poster).resizable().scaledToFit().fades() } }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            // The picture is white. On a white page a hairline says where it ends.
            .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
            .frame(maxHeight: .infinity)
            .accessibilityElement()
            .accessibilityLabel(content.words.joined(separator: ", "))
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(poster == nil ? "recap-poster-loading" : "recap-poster")
            if let file, let poster {
                ShareLink(item: file, preview: SharePreview(content.title, image: Image(uiImage: poster))) {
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
