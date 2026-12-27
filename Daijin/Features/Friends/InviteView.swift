import CoreImage.CIFilterBuiltins
import DaijinCore
import SwiftUI

/// The user's own code and handle. A friend's iPhone camera reads the code and
/// opens this person in Daijin.
struct InviteCard: View {
    @Environment(AppModel.self) private var app
    @State private var code: UIImage?

    var body: some View {
        let handle = app.social.handle
        VStack(spacing: Space.medium) {
            ZStack {
                if let code {
                    Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: 208, height: 208)
            // Cameras want dark on light, whatever the page is.
            .padding(Space.medium)
            .background(.white, in: .rect(cornerRadius: Radius.photo, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel("Your code. A friend’s camera opens you in Daijin.")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("invite-code")
            Text("@\(handle)").type(.display).shrinksToFit(.display).accessibilityIdentifier("invite-handle")
        }
        .task(id: handle) { code = Self.code(for: handle) }
    }

    static func code(for handle: String) -> UIImage? {
        guard let invite = FriendInvite(handle: handle) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(invite.url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let small = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let drawn = CIContext().createCGImage(small, from: small.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }
}

/// The code on a page of its own, from People.
struct InvitePage: View {
    var body: some View {
        ScrollView {
            InviteCard()
                .padding(Space.page)
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.9 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
        .navigationTitle("Invite")
        .navigationBarTitleDisplayMode(.inline)
        .bottomAction { InviteLink().padding(.bottom, Space.small) }
    }
}

/// Hands a picture of the code, with a line of words, to the share sheet.
struct InviteLink: View {
    var isQuiet = false
    @Environment(AppModel.self) private var app
    @State private var picture: Image?

    var body: some View {
        let handle = app.social.handle
        let words = Self.words(handle: handle)
        Group {
            if let picture {
                ShareLink(item: picture, message: Text(words), preview: SharePreview("@\(handle) on Daijin", image: picture)) { label }
            } else {
                ShareLink(item: words) { label }
            }
        }
        .modifier(InviteStyle(isQuiet: isQuiet))
        .accessibilityIdentifier("invite-share")
        .task(id: handle) { picture = Self.picture(for: handle) }
    }

    @ViewBuilder
    private var label: some View {
        if isQuiet { Text("Send an invite").frame(maxWidth: .infinity, minHeight: Row.target).contentShape(.rect) } else { WideLabel("Send an invite") }
    }

    static func words(handle: String) -> String {
        "I’m @\(handle) on Daijin. Add me and we’ll see where each other eats."
    }

    /// Black on white in both modes: it leaves the app.
    private static func picture(for handle: String) -> Image? {
        guard let code = InviteCard.code(for: handle) else { return nil }
        let renderer = ImageRenderer(content: VStack(spacing: 28) {
            Image(.Cat.sit).resizable().scaledToFit().frame(width: 120)
            Image(uiImage: code).interpolation(.none).resizable().frame(width: 240, height: 240)
            Text("@\(handle)").font(TextRole.display.font)
            Text("Add me on Daijin").font(TextRole.body.font).foregroundStyle(Color(white: 0.4))
        }
        .foregroundStyle(.black)
        .frame(width: 400, height: 560)
        .background(.white)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large))
        renderer.scale = 3
        return renderer.uiImage.map(Image.init(uiImage:))
    }
}

private struct InviteStyle: ViewModifier {
    var isQuiet: Bool

    func body(content: Content) -> some View {
        if isQuiet { content } else { content.prominentAction().buttonBorderShape(.capsule) }
    }
}
