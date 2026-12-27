import DaijinCore
import SwiftUI

/// Friends' visits by week, newest first. There is no amount anywhere on it and
/// no place for one.
struct FeedView: View {
    @Binding var path: [FriendsRoute]
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    /// A visit the widget wants shown, and whether the feed may have it by now.
    private struct Asked: Equatable {
        var visit: SharedVisit.ID?
        var revision: Int
    }

    var body: some View {
        let social = app.social
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.extraLarge) {
                if social.isOffline { OfflineLine() }
                if let asking = social.incoming.first {
                    RequestLine(first: asking.profile, count: social.incoming.count) { path.append(.people) }
                }
                ForEach(social.weeks) { week in
                    Text(app.title(of: week))
                        .type(.display)
                        .shrinksToFit(.display)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("feed-week")
                    ForEach(week.items) { item in
                        FriendVisitView(item: item, photos: photos) {
                            path.append(.person(item.author))
                        } open: {
                            viewing = PhotoViewing(photos: app.viewed(allItems), first: item.photoID)
                        }
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing) { SharedVisit.ID($0.rawValue) }
        .overlay {
            if social.weeks.isEmpty, social.me != nil {
                VStack(spacing: Space.medium) {
                    // With nobody here yet, the page is the way to get somebody.
                    if social.friends.isEmpty { InviteCard() } else { CatView(pose: .friendsEmpty).frame(width: 240) }
                    Text(waiting).foregroundStyle(Color.secondaryInk).multilineTextAlignment(.center)
                }
                .padding(.horizontal, Space.page)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("feed-empty")
            }
        }
        .bottomAction(floats: true) {
            if social.friends.isEmpty, social.me != nil {
                VStack(spacing: Space.small) {
                    WideButton("Find friends") { path.append(.people) }.accessibilityIdentifier("find-friends")
                    InviteLink(isQuiet: true)
                }
            }
        }
        .refreshable { await social.refresh() }
        #if DEBUG
        .scrollPosition($scroll)
        #endif
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // A bar button drops its accessibility value, so the name says it.
                let new = social.news.newActivityCount
                Button(new > 0 ? "Activity, \(new) new" : "Activity", systemImage: new > 0 ? "bell.badge" : "bell") { path.append(.activity) }
                    .accessibilityIdentifier("friends-activity")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("People", systemImage: "person.badge.plus") { path.append(.people) }
                    .accessibilityIdentifier("friends-people")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Account", systemImage: "person.crop.circle") { path.append(.account) }
                    .accessibilityIdentifier("friends-account")
            }
        }
        .photoViewer($viewing, in: photos)
        .task(id: social.revision) { await social.markSeen() }
        .task(id: Asked(visit: social.visitToShow, revision: social.revision)) {
            // One taken back meanwhile leaves the feed as it is.
            guard let id = social.visitToShow, social.me != nil else { return }
            social.visitToShow = nil
            if let item = allItems.first(where: { $0.id == id }) { viewing = PhotoViewing(photos: app.viewed(allItems), first: item.photoID) }
        }
        #if DEBUG
        .task { await showAsked() }
        .sheet(item: $reported) { ReportSheet(profile: $0.author, visit: $0.visit) }
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        #endif
    }

    private var waiting: String {
        let social = app.social
        if !social.friends.isEmpty { return "Nothing from friends yet" }
        let asked = social.outgoing.map(\.profile.firstName)
        return asked.isEmpty ? "Friends scan this to find you" : "Waiting for \(asked.formatted(.list(type: .and)))"
    }

    private var allItems: [FeedItem] { app.social.weeks.flatMap(\.items) }

    #if DEBUG
    @State private var reported: FeedItem?
    @State private var spotShown: SharedSpot?
    @State private var scroll = ScrollPosition()

    private func showAsked() async {
        while allItems.isEmpty { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
        guard let first = allItems.first else { return }
        switch FriendsDebug.screen {
        case "photo": viewing = PhotoViewing(photos: app.viewed(allItems), first: first.photoID)
        case "report": reported = first
        case "visit": scroll.scrollTo(y: 600)
        case "spot":
            // A place the map doesn't have, which the sample's friends never go to.
            var spot = SharedSpot(first)
            spot.name = "Second Cup"
            spot.reference = PlaceReference(provider: .manual, providerPlaceID: nil, name: "Second Cup", city: "chennai", category: "cafe")
            spotShown = spot
        default: break
        }
    }
    #endif
}

extension AppModel {
    /// Friends' visits for the photo viewer. A friend's photo never has an amount.
    func viewed(_ items: [FeedItem]) -> [ViewedPhoto] {
        items.compactMap { item in
            item.moment.map {
                let facts = social.facts(SharedSpot(item))
                return ViewedPhoto(
                    id: item.photoID, moment: $0, place: facts.name, time: item.visit.visitedAt, person: item.author.displayName, note: item.visit.note ?? "", area: facts.area,
                    paw: .init(visit: item.id, isOn: item.isPawedByMe)
                )
            }
        }
    }
}

/// Who waits for an answer, ahead of everything else.
private struct RequestLine: View {
    var first: SocialProfile
    var count: Int
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.row) {
                PersonMark(first.displayName, picture: first.avatarPath)
                Text(count == 1 ? "\(first.displayName) wants to be friends" : "\(count) people want to be friends")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(TextRole.stamp.font)
                    .foregroundStyle(Color.secondaryInk)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Row.target)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("feed-requests")
    }
}

/// The feed as it was, because the server can't be reached.
private struct OfflineLine: View {
    var body: some View {
        Label("Daijin can’t reach the server right now", systemImage: "wifi.slash")
            .type(.sub)
            .accessibilityIdentifier("feed-offline")
    }
}
