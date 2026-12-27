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
            // The cat holds it up. Still, so that a camera can read it.
            CatArt.invite.image()
                .resizable()
                .scaledToFit()
                .overlay {
                    GeometryReader { box in
                        let card = CatArt.inviteCard, side = box.size.width * card.side
                        // Printed on the card, which is light in both modes, between the paws.
                        Group {
                            if let code { Image(uiImage: code).interpolation(.none).resizable().scaledToFit().blendMode(.multiply) }
                        }
                        .frame(width: side, height: side)
                        .position(x: box.size.width * card.center.x, y: box.size.height * card.center.y)
                    }
                }
                .frame(maxWidth: 400)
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

/// The code on a page of its own, from People, and the way to read a friend's.
struct InvitePage: View {
    @State private var isScanning = false

    var body: some View {
        CenteredPage { InviteCard().padding(Space.page) }
            .background(Color.ground)
            .navigationTitle("Invite")
            .navigationBarTitleDisplayMode(.inline)
            .bottomAction {
                VStack(spacing: Space.small) {
                    InviteLink()
                    QuietButton("Scan a code") { isScanning = true }.accessibilityIdentifier("invite-scan")
                }
                .padding(.bottom, Space.small)
            }
            .scansInvites($isScanning)
            #if DEBUG
            .onAppear { if ScanDebug.takeOpening() { isScanning = true } }
            #endif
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
        let words = "I’m @\(handle) on Daijin. Add me and we’ll see where each other eats."
        // A link says how to get the app too, where the owner has a page for that.
        let link = FriendInvite(handle: handle)?.webURL(host: FriendInvite.hostOfThisBuild)
        return link.map { "\(words) \($0.absoluteString)" } ?? words
    }

    /// Black on white in both modes: it leaves the app.
    private static func picture(for handle: String) -> Image? {
        guard let code = InviteCard.code(for: handle) else { return nil }
        let renderer = ImageRenderer(content: VStack(spacing: 28) {
            CatArt.friendsTwo.image().resizable().scaledToFit().frame(width: 220)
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

extension FriendInvite {
    /// From `Config/Supabase.local.xcconfig`, by way of Info.plist. `nil` when it isn't set.
    static let hostOfThisBuild = (Bundle.main.object(forInfoDictionaryKey: "DaijinInviteHost") as? String).flatMap(host)
}
