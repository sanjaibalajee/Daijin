import DaijinCore
import SwiftUI

/// Friends' visits by week, newest first. There is no amount anywhere on it and
/// no place for one.
struct FeedView: View {
    @Binding var path: [FriendsRoute]
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    /// Typed to find a friend or a place.
    @State private var wanted = ""
    @Namespace private var photos

    /// A visit the widget wants shown, and whether the feed may have it by now.
    private struct Asked: Equatable {
        var visit: SharedVisit.ID?
        var revision: Int
    }

    var body: some View {
        let social = app.social, weeks = shown
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.extraLarge) {
                if social.isOffline { OfflineLine() }
                if let asking = social.incoming.first {
                    RequestLine(first: asking.profile, count: social.incoming.count) { path.append(.people) }
                }
                ForEach(weeks) { week in
                    Text(app.title(of: week.interval))
                        .type(.display)
                        .shrinksToFit(.display)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("feed-week")
                    ForEach(week.groups) { group in
                        if group.isTable {
                            TableVisitView(group: group, photos: photos, viewed: viewing?.front) { path.append(.person($0)) } open: { open($0) }.fades()
                        } else {
                            let item = group.items[0]
                            FriendVisitView(item: item, photos: photos) { path.append(.person(item.author)) } open: { open(item) }.fades()
                        }
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            // What was reported, muted or blocked goes, and the rest closes up.
            .motion(Motion.move, value: weeks.flatMap(\.groups).map(\.id))
            .motion(Motion.fade, value: social.isOffline)
        }
        .followsPhotoViewer(followed) { row(of: $0) }
        .overlay {
            if weeks.isEmpty, !query.isEmpty {
                CatNote("Nothing from friends like that", .confused, width: 120).accessibilityIdentifier("feed-nothing-found")
            } else if weeks.isEmpty, social.me != nil {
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
        .modifier(FeedSearch(isOffered: social.friends.count > Self.handful || !query.isEmpty || asksToFind, text: $wanted))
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
        if !social.friends.isEmpty {
            // An empty page after muting somebody is no riddle.
            return social.friends.allSatisfy { social.isMuted($0.id) } ? "Everyone here is muted" : "Nothing from friends yet"
        }
        let asked = social.outgoing.map(\.profile.firstName)
        return asked.isEmpty ? "Friends scan this to find you" : "Waiting for \(asked.formatted(.list(type: .and)))"
    }

    // MARK: - What is shown

    /// With this many friends the feed is still easy to look through.
    private static let handful = 5

    private var query: String { wanted.trimmingCharacters(in: .whitespaces) }

    /// The feed, or what of it has to do with the words typed. A table stays whole.
    private var shown: [FeedGroupWeek] {
        guard !query.isEmpty else { return app.social.tables }
        return app.social.tables.compactMap { $0.keeping(matches) }
    }

    private func matches(_ item: FeedItem) -> Bool {
        let author = app.social.isMine(item) ? "" : "\(item.author.displayName) @\(item.author.handle)"
        return [author, app.social.facts(SharedSpot(item)).name, item.visit.note ?? ""].contains { $0.localizedStandardContains(query) }
    }

    private var allItems: [FeedItem] { shown.flatMap(\.groups).flatMap(\.items) }

    private func open(_ item: FeedItem) { viewing = PhotoViewing(photos: app.viewed(allItems), first: item.photoID) }

    /// The row a photo is in: its own, or its table's.
    private func row(of photo: Visit.ID) -> SharedVisit.ID {
        let id = SharedVisit.ID(photo.rawValue)
        return shown.lazy.flatMap(\.groups).first { $0.items.contains { $0.id == id } }?.id ?? id
    }

    private var followed: PhotoViewing? {
        #if DEBUG
        viewing ?? led
        #else
        viewing
        #endif
    }

    private var asksToFind: Bool {
        #if DEBUG
        FriendsDebug.screen == "find"
        #else
        false
        #endif
    }

    #if DEBUG
    @State private var reported: FeedItem?
    @State private var spotShown: SharedSpot?
    @State private var scroll = ScrollPosition()
    /// Leads the feed to a row, as paging in the viewer does.
    @State private var led: PhotoViewing?

    private func showAsked() async {
        while allItems.isEmpty { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
        guard let first = allItems.first else { return }
        switch FriendsDebug.screen {
        case "photo": viewing = PhotoViewing(photos: app.viewed(allItems), first: first.photoID)
        case "report": reported = first
        case "visit": scroll.scrollTo(y: 600)
        case "find": wanted = FriendsDebug.query
        case "table":
            // `-friendsQuery Asha` takes the table with that name at it.
            let tables = app.social.tables.flatMap(\.groups).filter(\.isTable), asked = FriendsDebug.query
            let one = tables.first { asked.isEmpty || $0.items.contains { $0.author.displayName.localizedStandardContains(asked) } } ?? tables.first
            if let photo = one?.items.first?.photoID { led = PhotoViewing(photos: [], first: photo, front: photo) }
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
            social.moment(of: item).map {
                let spot = SharedSpot(item), facts = social.facts(spot)
                var photo = ViewedPhoto(
                    id: item.photoID, moment: $0, place: facts.name, time: item.visit.visitedAt, note: item.visit.note ?? "", area: facts.area, spot: spot
                )
                // The user's own, at a friend's table, takes no paw and no report.
                if social.isMine(item) {
                    photo.person = "You"
                } else {
                    photo.person = item.author.displayName
                    photo.paw = .init(visit: item.id, isOn: item.isPawedByMe)
                    photo.author = item.author
                    photo.visit = item.visit
                }
                return photo
            }
        }
    }
}

/// Finding a friend or a place, tucked above the feed until it is pulled down.
/// With a handful of friends there is nothing to find, and no field.
private struct FeedSearch: ViewModifier {
    var isOffered: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isOffered {
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "A friend, a place or a dish")
        } else {
            content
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
