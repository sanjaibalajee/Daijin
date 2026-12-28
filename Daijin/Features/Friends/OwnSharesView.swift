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
        .clearsBar()
        .pageGround()
        .overlay {
            if shares?.isEmpty == true {
                CatNote("Friends see nothing of yours", .privacy, width: 200)
                .accessibilityIdentifier("shares-empty")
            }
        }
        .navigationTitle("Shared visits")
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
            return ViewedPhoto(
                id: photoID(share), moment: $0, place: facts.name, time: share.visitedAt, note: share.note, area: facts.area, spot: share.spot,
                journalVisit: share.visit?.id
            )
        }
    }
}

private struct OwnShareView: View {
    var share: SocialModel.OwnShare
    var photos: Namespace.ID
    var open: () -> Void
    @Environment(AppModel.self) private var app
    @State private var isEditing = false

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
                    if let stillSeen { Section(stillSeen) { choices } } else { choices }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.secondaryInk)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                        .contentShape(.rect)
                }
                .padding(.top, -Space.row)
                .accessibilityLabel("Who sees \(facts.name)")
                .accessibilityValue(stillSeen ?? "")
                .accessibilityIdentifier("share-menu")
                .sheet(isPresented: $isEditing) { if let visit = share.visit { RefusedNoteSheet(visit: visit) } }
            }
            // The page is what friends see. That only some of them do has to be said.
            SharingWords(sharing: share.sharing, visit: share.visit, isClose: share.isClose, saysShared: share.isClose)
        }
        .task(id: share.spot.appleID) { await app.social.lookUp(share.spot.appleID) }
    }

    /// Fewer people were chosen, and the server hasn't heard yet.
    private var stillSeen: String? {
        share.sharing == .stillSeen ? SharingWords.stillSeen(isClose: share.isClose) : nil
    }

    /// Everybody but whom it is for already, by the user's own choice and not by what was sent.
    @ViewBuilder
    private var choices: some View {
        if let visit = share.visit {
            if case .refused = share.sharing { RefusedActions(visit: visit, isEditing: $isEditing) }
            ForEach([Visit.Audience.friends, .closeFriends].filter { $0 != visit.audience }, id: \.self) { other in
                Button(other.name, systemImage: other.symbol) { Task { await app.setAudience(other, for: visit.id) } }
                    .accessibilityIdentifier("share-other-friends")
            }
        }
        if share.sharing != .stillSeen || share.visit.map({ $0.audience != .onlyMe }) == true {
            Button("Only me", systemImage: "lock") { Task { await app.social.stopSharing(share) } }
                .accessibilityIdentifier("share-only-me")
        }
    }
}
