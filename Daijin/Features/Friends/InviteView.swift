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
        // Read by an iPhone without Daijin, a web address still leads somewhere.
        filter.message = Data((invite.webURL(host: FriendInvite.hostOfThisBuild) ?? invite.url).absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let small = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let drawn = CIContext().createCGImage(small, from: small.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }
}

/// Two people at one table: one shows the code and the other reads it. Whoever
/// asked meanwhile is answered right here.
struct AddFriendPage: View {
    private enum Side: String, CaseIterable, Identifiable {
        case code = "My code", scan = "Scan"

        var id: Self { self }
    }

    @Environment(AppModel.self) private var app
    @State private var side = Side.code

    var body: some View {
        VStack(spacing: 0) {
            Picker("My code, or scan a friend’s", selection: $side) {
                ForEach(Side.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 400)
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .accessibilityIdentifier("invite-side")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(app.social.incoming) { RequestRow(profile: $0.profile).fades() }
            }
            .padding(.horizontal, Space.page)
            .motion(Motion.move, value: app.social.incoming.map(\.id))
            ZStack {
                switch side {
                case .code:
                    CenteredPage { InviteCard().padding(Space.page) }
                        .bottomAction { InviteLink().padding(.bottom, Space.small) }
                        .fades()
                case .scan:
                    ScanPane { app.social.take($0) }.fades()
                }
            }
            .motion(Motion.fade, value: side)
        }
        .pageGround()
        .navigationTitle("Add a friend")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(Haptic.selection, trigger: side)
        .watchesFriends()
        #if DEBUG
        .onAppear { if ScanDebug.takeOpening() { side = .scan } }
        #endif
    }
}

/// Hands an invite to the share sheet: a link that also helps somebody without
/// the app, where the owner has a page for that, and a line of words otherwise.
/// A picture of the code would reach the very phone that has to scan it.
struct InviteLink: View {
    @Environment(AppModel.self) private var app
    @State private var picture: Image?

    var body: some View {
        let handle = app.social.handle, words = Self.words(handle: handle)
        Group {
            if let link = FriendInvite(handle: handle)?.webURL(host: FriendInvite.hostOfThisBuild) {
                if let picture {
                    ShareLink(item: link, message: Text(words), preview: SharePreview("@\(handle) on Daijin", image: picture)) { WideLabel("Send an invite") }
                } else {
                    ShareLink(item: link, message: Text(words)) { WideLabel("Send an invite") }
                }
            } else {
                ShareLink(item: words) { WideLabel("Send an invite") }
            }
        }
        .prominentAction()
        .buttonBorderShape(.capsule)
        .accessibilityIdentifier("invite-share")
        .task(id: handle) { if FriendInvite.hostOfThisBuild != nil { picture = Self.picture(for: handle) } }
    }

    static func words(handle: String) -> String { "I’m @\(handle) on Daijin. Add me and we’ll see where each other eats." }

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

extension FriendInvite {
    /// From `Config/Supabase.local.xcconfig`, by way of Info.plist. `nil` when it isn't set.
    static let hostOfThisBuild = (Bundle.main.object(forInfoDictionaryKey: "DaijinInviteHost") as? String).flatMap(host)
}
