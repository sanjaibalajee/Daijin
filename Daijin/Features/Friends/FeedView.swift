import DaijinCore
import SwiftUI

/// Friends' visits by week, newest first. There is no amount anywhere on it and
/// no place for one.
struct FeedView: View {
    @Binding var path: [FriendsRoute]
    /// A plan, a note or a conversation to open.
    @Binding var page: TogetherRoute?
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    /// Typed to find a friend or a place.
    @State private var wanted = ""
    /// Visits that were new when the feed came up. They stay marked until it is left.
    @State private var new: Set<SharedVisit.ID> = []
    /// When the feed was looked at before this time.
    @State private var lastLook: Date?
    @State private var hasLooked = false
    /// Something from before, on a day when friends are quiet. It stays until the feed is left.
    @State private var quiet: QuietDay?
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var photos

    /// A visit the widget wants shown, and whether the feed may have it by now.
    private struct Asked: Equatable {
        var visit: SharedVisit.ID?
        var revision: Int
    }

    private struct Look: Equatable {
        var isShown: Bool
        var revision: Int
    }

    private static let lookKey = SocialProfile.ID("feed")

    var body: some View {
        let social = app.social, weeks = shown, lastNew = query.isEmpty ? self.lastNew : nil, quiet = query.isEmpty ? shownQuiet : nil
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.extraLarge) {
                if social.isOffline { OfflineLine() }
                if social.noticesQuestion != nil, query.isEmpty { NoticesQuestion() }
                if asksInPlace { VStack(alignment: .leading, spacing: 0) { ForEach(social.incoming) { RequestRow(profile: $0.profile) } } }
                if hasLines { TogetherAbove(path: $path, page: $page) }
                if weeks.isEmpty, query.isEmpty, social.me != nil {
                    if !awaited.isEmpty {
                        FirstEvening(friends: awaited, path: $path, page: $page).accessibilityElement(children: .contain).accessibilityIdentifier("feed-empty")
                    } else if hasRowsAbove {
                        // Under what waits. With nothing waiting it stands in the middle of the page.
                        nobody.frame(maxWidth: .infinity)
                    }
                }
                // Nothing is new, so it stands where that would.
                if let quiet, lastNew == nil { QuietVisit(day: quiet) { path.append(.person($0)) }.fades() }
                ForEach(weeks) { week in
                    Text(app.title(of: week.interval))
                        .type(.display)
                        .shrinksToFit(.display)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("feed-week")
                    ForEach(week.groups) { group in
                        if group.isTable {
                            TableVisitView(group: group, photos: photos, viewed: viewing?.front, new: new) { path.append(.person($0)) } open: { open($0) }.fades()
                        } else {
                            let item = group.items[0]
                            FriendVisitView(item: item, photos: photos, isNew: new.contains(item.id)) { path.append(.person(item.author)) } open: { open(item) }.fades()
                        }
                        if group.id == lastNew {
                            CaughtUp(since: lastLook).fades()
                            if let quiet { QuietVisit(day: quiet) { path.append(.person($0)) }.fades() }
                        }
                    }
                }
                // A year of friends is more than one read. Looking for something has a page of its own.
                if social.hasEarlier, query.isEmpty { Color.clear.frame(height: 1).accessibilityHidden(true).onAppear { social.showEarlier() } }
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
        .clearsBar()
        .overlay {
            if weeks.isEmpty, !query.isEmpty {
                CatNote("Nothing from friends like that", .plate, width: 120).accessibilityIdentifier("feed-nothing-found")
            } else if weeks.isEmpty, social.me != nil, !hasRowsAbove, awaited.isEmpty {
                nobody.padding(.horizontal, Space.page)
            }
        }
        .bottomAction(floats: true) {
            if social.friends.isEmpty, social.me != nil {
                VStack(spacing: Space.small) {
                    InviteLink()
                    QuietButton("Find friends") { path.append(.people) }.accessibilityIdentifier("find-friends")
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
        .task(id: Look(isShown: app.tab == .friends && scenePhase != .background, revision: social.revision)) { await see() }
        // Two people who just became friends look at this page side by side.
        .watchesFriends(isOn: app.tab == .friends && social.me != nil && social.tables.isEmpty)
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

    /// A plan, a note or a wish stands above the feed, and with friends also who asks to be one.
    private var hasLines: Bool {
        let lines = TogetherAbove.lines(app)
        return query.isEmpty && (lines.hasMore || !lines.shown.isEmpty)
    }

    /// Before the first friend a request is what the page is about, and is answered right here.
    private var asksInPlace: Bool { query.isEmpty && app.social.friends.isEmpty && !app.social.incoming.isEmpty }
    private var hasRowsAbove: Bool { hasLines || asksInPlace }

    /// Friends whose first visit is still to come.
    private var awaited: [SocialProfile] { app.social.shownFriends.filter { !app.social.isMuted($0.id) } }

    // MARK: - What is new

    /// The row after which everything was seen before.
    private var lastNew: SharedVisit.ID? {
        guard !new.isEmpty else { return nil }
        return app.social.tables.reversed().lazy.flatMap { $0.groups.reversed() }.first { $0.items.contains { new.contains($0.id) } }?.id
    }

    /// Everything here is seen from now on, and marked until the user leaves.
    private func see() async {
        guard app.tab == .friends, scenePhase != .background else {
            new = []
            quiet = nil
            hasLooked = false
            return
        }
        let social = app.social
        guard social.me != nil else { return }
        if !hasLooked {
            hasLooked = true
            lastLook = social.looks.look(at: Self.lookKey, now: social.clock, isSample: app.isDemo)
        }
        new.formUnion(social.newVisits.map(\.id))
        quiet = await app.lookBack(on: social.clock)
        await social.markSeen()
    }

    /// Not where the visit already stands at the top, in the newest week.
    private var shownQuiet: QuietDay? {
        #if DEBUG
        // The sample's friends share all the time, so there the newest week has nearly everything.
        if QuietDebug.isOn { return quiet }
        #endif
        guard let quiet, let first = app.social.tables.first, !first.groups.flatMap(\.items).contains(where: { $0.id == quiet.item.id }) else { return nil }
        return quiet
    }

    /// No visit to show yet.
    private var nobody: some View {
        VStack(spacing: Space.medium) {
            // With nobody here yet, the page is the way to get somebody.
            if app.social.friends.isEmpty { InviteCard() } else { CatView(pose: .friendsEmpty).frame(width: 240) }
            Text(waiting).foregroundStyle(Color.secondaryInk).multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-empty")
    }

    private var waiting: String {
        let social = app.social
        // An empty page after muting or reporting somebody is no riddle.
        if !social.friends.isEmpty { return social.shownFriends.isEmpty ? "Everyone here is hidden" : "Everyone here is muted" }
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
                    photo.journalVisit = social.ownVisits[item.id]
                } else {
                    photo.person = item.author.displayName
                    photo.author = item.author
                    photo.item = item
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

/// One visit from before, while nothing comes from friends. Its photo opens by
/// itself: the feed has the same one further down.
private struct QuietVisit: View {
    var day: QuietDay
    var openAuthor: (SocialProfile) -> Void
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    var body: some View {
        let item = day.item
        VStack(alignment: .leading, spacing: Space.medium) {
            // As today's round and the widget say it.
            Text(EarlierWords.here(
                item.author.firstName, isTogether: day.kind == .table, item.visit.visitedAt, now: app.social.clock, calendar: app.calendar
            ))
            .type(.title)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("feed-quiet")
            FriendVisitView(item: item, photos: photos) { openAuthor(item.author) } open: {
                viewing = PhotoViewing(photos: app.viewed([item]), first: item.photoID)
            }
        }
        .photoViewer($viewing, in: photos)
    }
}

/// Under the last new visit: the rest was seen before.
private struct CaughtUp: View {
    var since: Date?
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: Space.medium) {
            CatView(pose: .happy).frame(width: 72)
            VStack(alignment: .leading, spacing: 0) {
                Text("You’re all caught up").fontWeight(.semibold)
                if let since { Text("That’s everyone \(app.since(since))").type(.sub) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("caught-up")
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
