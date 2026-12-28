import DaijinCore
import SwiftUI

/// What friends did that is about the user: paws, who wants to go where they
/// went and who then did, who became a friend, and plans, notes and replies.
struct FriendActivityView: View {
    @Environment(AppModel.self) private var app
    @State private var opened: VisitRef?
    @State private var viewing: PhotoViewing?
    @State private var page: TogetherRoute?
    @Namespace private var photos
    /// What was new when the page opened. Looking at it must not move it down.
    @State private var new: Set<SocialActivity.ID>?

    var body: some View {
        let all = app.social.activity
        let fresh = all.filter { new?.contains($0.id) ?? $0.isNew }, rest = all.filter { !(new?.contains($0.id) ?? $0.isNew) }
        Page {
            if !fresh.isEmpty {
                GroupHeading("New")
                ForEach(fresh) { row($0) }
            }
            if !rest.isEmpty {
                if !fresh.isEmpty { GroupHeading("Earlier") }
                ForEach(rest) { row($0) }
            }
        }
        .overlay {
            if all.isEmpty {
                CatNote("Nothing yet", CatMotion.Clip.yawn)
                .accessibilityIdentifier("activity-empty")
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await app.social.refresh() }
        .visitSheet($opened)
        .togetherSheet($page)
        .photoViewer($viewing, in: photos)
        .motion(Motion.move, value: all.map(\.id))
        .task(id: app.social.revision) {
            new = (new ?? []).union(app.social.activity.filter(\.isNew).map(\.id))
            await app.social.markActivitySeen()
        }
    }

    @ViewBuilder
    private func row(_ activity: SocialActivity) -> some View {
        if let about = TogetherRoute(activity) {
            Button { page = about } label: { FriendActivityRow(activity: activity) }
                .buttonStyle(PressableStyle())
        } else if let visit = activity.visit {
            Button { Task { await open(visit.id) } } label: {
                FriendActivityRow(activity: activity)
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint(activity.kind == .went ? "Opens their photo" : "Opens your visit")
        } else {
            NavigationLink(value: FriendsRoute.person(activity.profile)) { FriendActivityRow(activity: activity) }
                .navigationLinkIndicatorVisibility(.hidden)
        }
    }

    /// The journal's page of the visit. One made on another iPhone isn't in
    /// this journal, and then its photo shows as friends see it.
    private func open(_ visit: SharedVisit.ID) async {
        if let id = await app.social.ownVisit(visit) {
            opened = VisitRef(id: id)
        } else if let photo = await app.social.photo(of: visit) {
            viewing = PhotoViewing(photos: [photo], first: photo.id)
        } else {
            app.problem = "That visit is no longer there."
        }
    }
}

private struct FriendActivityRow: View {
    var activity: SocialActivity
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let place = activity.visit.map { app.social.facts(SharedSpot($0)) }.flatMap { $0.isNamed ? $0.name : nil }
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
        layout {
            PersonMark(activity.profile.displayName, picture: activity.profile.avatarPath, side: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(activity.sentence(at: place)).fixedSize(horizontal: false, vertical: true)
                Text(app.friendlyTime(activity.at)).type(.sub)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: symbol).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
        }
        .padding(.vertical, Space.small)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity")
    }

    private var symbol: String {
        switch activity.kind {
        case .paw: "pawprint"
        case .want: "bookmark"
        case .went: "bookmark.fill"
        case .friend: "person.2"
        case .planAsked, .planSettled, .planCancelled, .planAnswered, .planLine: "calendar"
        case .noteLeft, .noteThanked: "envelope"
        case .reply: "bubble.left"
        }
    }
}
