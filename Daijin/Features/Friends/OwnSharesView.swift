import DaijinCore
import SwiftUI

/// The user's own visits, as a friend sees them, with the ones that still wait.
struct OwnSharesView: View {
    @Environment(AppModel.self) private var app
    @State private var shares: [SocialModel.OwnShare]?
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.extraLarge) {
                ForEach(shares ?? []) { share in
                    OwnShareView(share: share, photos: photos) {
                        viewing = PhotoViewing(photos: (shares ?? []).compactMap(viewed), first: photoID(share))
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing) { SharedVisit.ID($0.rawValue) }
        .background(Color.ground)
        .overlay {
            if shares?.isEmpty == true {
                VStack(spacing: Space.medium) {
                    CatView(pose: .sleep).frame(width: 132)
                    Text("Friends see nothing of yours").foregroundStyle(Color.secondaryInk)
                }
                .accessibilityIdentifier("shares-empty")
            }
        }
        .navigationTitle("What friends see")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await app.social.refresh() }
        .photoViewer($viewing, in: photos)
        .task(id: app.social.revision) { shares = await app.social.ownShares() }
    }

    private func photoID(_ share: SocialModel.OwnShare) -> Visit.ID { Visit.ID(share.id.rawValue) }

    /// Without an amount here too: this is what a friend sees.
    private func viewed(_ share: SocialModel.OwnShare) -> ViewedPhoto? {
        share.moment.map {
            let facts = app.social.facts(share.spot)
            return ViewedPhoto(id: photoID(share), moment: $0, place: facts.name, time: share.visitedAt, note: share.note, area: facts.area)
        }
    }
}

private struct OwnShareView: View {
    var share: SocialModel.OwnShare
    var photos: Namespace.ID
    var open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let facts = app.social.facts(share.spot)
        VStack(alignment: .leading, spacing: Space.small) {
            if let moment = share.moment {
                Button(action: open) { MomentPhoto(moment: moment, place: facts.name) }
                    .buttonStyle(.plain)
                    .photoSource(Visit.ID(share.id.rawValue), in: photos)
                    .accessibilityHint("Opens the photo")
            }
            HStack(alignment: .top, spacing: Space.small) {
                VisitLines(name: facts.name, time: app.friendlyTime(share.visitedAt), detail: [share.note, facts.area])
                    .accessibilityIdentifier("own-share")
                Menu {
                    Button("Only me", systemImage: "lock") { Task { await app.social.stopSharing(share) } }
                        .accessibilityIdentifier("share-only-me")
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.secondaryInk)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                        .contentShape(.rect)
                }
                .padding(.top, -Space.row)
                .accessibilityLabel("Who sees \(facts.name)")
                .accessibilityIdentifier("share-menu")
            }
            SharingWords(sharing: share.sharing)
        }
        .task(id: share.spot.appleID) { await app.social.lookUp(share.spot.appleID) }
    }
}
