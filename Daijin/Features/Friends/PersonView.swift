import DaijinCore
import SwiftUI

/// The three sides of a person: their visits, their towns, and what the two have to do with each other.
enum PersonSide: String, CaseIterable, Identifiable {
    case journal = "Journal", cities = "Cities", together = "Together"

    var id: Self { self }
}

/// One person. It opens on their map, with their picture across its lower
/// edge, and under the name are three pages: Journal, Cities and Together.
/// Someone who isn't a friend shows their name and what can be done about it,
/// and nothing else. The user's own page is the same one, as friends see it.
struct PersonView: View {
    var profile: SocialProfile
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var content: PersonContent?
    @State private var loaded: LoadKey?
    @State private var side = PersonSide.journal
    @State private var stage = Stage.map
    @State private var scroll = PersonScroll()
    @State private var position = ScrollPosition()
    /// How much of the page's top is under the bar.
    @State private var topInset: CGFloat = 0
    /// Where the name ends and where the pages begin, from the page's top.
    @State private var nameEnd = CGFloat.infinity
    @State private var headerEnd = CGFloat.infinity
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @State private var together: TogetherRoute?
    @State private var page: Subpage?
    @State private var showsMap = false
    @State private var isEditing = false
    @State private var picksSpot = false
    /// Where a note is to be left, once the search for the place is away.
    @State private var noteSpot: TogetherPlace?
    @State private var asked = 0
    @State private var isUnblocking = false
    @State private var rings = 0
    /// What they shared since the user last looked, the oldest first, and when that was.
    @State private var news: [ViewedPhoto] = []
    @State private var lastLook: Date?
    @Namespace private var photos
    @Namespace private var map

    /// How far the page is scrolled, in the few steps that change something.
    private enum Stage: Int, Comparable {
        case map, page, named, pinned

        static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }
    }

    /// What opens from here. Kept as an identifier, so a page shows what is known now.
    private enum Subpage: Hashable, Identifiable {
        case trip(Trip.ID), town(Town.ID), shares

        var id: Self { self }
    }

    private struct LoadKey: Equatable {
        var friends: Int
        var journal: Int
        /// Apple's answers bring names, spots, and with them towns.
        var answers: Int
    }

    private nonisolated static let space = "person"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                header.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { headerEnd = $0 }
                if opens, let content {
                    Section {
                        rows(content)
                    } header: {
                        PersonSides(sides: sides, side: side, top: topInset, isPinned: stage == .pinned) { turn(to: $0) }
                    }
                }
            }
            .coordinateSpace(.named(Self.space))
            .padding(.bottom, Space.extraLarge)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in follow(offset) }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .gesture(PageSwipe(canGoBack: opens && neighbour(-1) != nil, canGoOn: opens && neighbour(1) != nil) { step in
            if let next = neighbour(step) { turn(to: next) }
        })
        .followsPhotoViewer(viewing) { row(of: $0) }
        .pageGround(tint)
        // What opens from here keeps their color.
        .environment(\.pageTint, tint)
        .navigationTitle(profile.displayName)
        .navigationBarTitleDisplayMode(.inline)
        // Their name on the page is the heading, until it is out of sight.
        .toolbar(removing: stage < .named ? .title : nil)
        .toolbarBackgroundVisibility(hasMap && stage == .map ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            if !isMe {
                ToolbarItem(placement: .topBarTrailing) { PersonMenu(profile: profile, allowsRemoving: true) }
            }
        }
        .refreshable { await app.social.refresh() }
        .navigationDestination(item: $page) { subpage($0) }
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .sheet(isPresented: $isEditing) { ProfileEditor(name: app.social.displayName, handle: app.social.handle, about: app.social.me?.about ?? "") }
        .sheet(isPresented: $picksSpot) {
            if let noteSpot { together = .newNote(noteSpot, for: profile.id) }
            noteSpot = nil
        } content: {
            PlacePicker(title: "Where", purpose: .look) { noteSpot = TogetherPlace($0) }
        }
        .togetherSheet($together)
        .fullScreenCover(isPresented: $showsMap) {
            if let content { PersonMapView(content: content).navigationTransition(.zoom(sourceID: PersonMap.source, in: map)) }
        }
        .sensoryFeedback(Haptic.cat, trigger: asked)
        .sensoryFeedback(Haptic.selection, trigger: side)
        .sensoryFeedback(Haptic.selection, trigger: rings)
        .task(id: LoadKey(friends: app.social.revision, journal: app.journalRevision, answers: app.social.appleAnswers.count)) { await load() }
        // They may answer while the user looks.
        .watchesFriends(isOn: app.social.tie(with: profile.id) == .askedByMe)
    }

    // MARK: - Reading

    /// The color their name has everywhere.
    private var tint: Tint { Tint(for: isMe ? app.social.displayName : profile.displayName) }
    private var isMe: Bool { app.social.isMe(profile.id) }
    private var isHidden: Bool { app.social.isHidden(profile.id) }
    /// Everything but the name is for friends, and nothing of somebody the user reported.
    private var opens: Bool { isMe || app.social.tie(with: profile.id) == .friend && !isHidden }
    /// Before anything is read the map's room is kept. With nothing to put on it there is none.
    private var hasMap: Bool { opens && (content.map { !$0.dots.isEmpty } ?? (loaded == nil)) }
    /// With oneself there is nothing to do together.
    private var sides: [PersonSide] { isMe ? [.journal, .cities] : PersonSide.allCases }

    private func load() async {
        let key = LoadKey(friends: app.social.revision, journal: app.journalRevision, answers: app.social.appleAnswers.count)
        // Apple answers one place after the other. The page waits for a pause between them.
        if let loaded, loaded.friends == key.friends, loaded.journal == key.journal {
            guard loaded != key else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        let next = await app.person(profile.id)
        guard !Task.isCancelled else { return }
        let isFirst = content == nil
        if isFirst, !isMe, let next, opens { noteLook(at: next) }
        withAnimation(isFirst ? Motion.fade : nil) { content = next }
        loaded = key
        #if DEBUG
        if isFirst, let next { showAsked(next) }
        #endif
    }

    /// Once for each opening of the page, so it doesn't change while they read.
    private func noteLook(at content: PersonContent) {
        let now = app.social.clock
        lastLook = app.social.looks.look(at: profile.id, now: now, isSample: app.isDemo)
        guard let lastLook else { return }
        let new = Set(content.page.visits.filter { $0.visit.visibleAt > lastLook }.map(\.photoID))
        news = content.photos.filter { new.contains($0.id) }.reversed()
    }

    #if DEBUG
    private func showAsked(_ content: PersonContent) {
        switch FriendsDebug.takePersonScreen() {
        case "personCities": side = .cities
        case "common": side = .together
        case "personMap": showsMap = !content.dots.isEmpty
        case "personTrip": page = content.trips.first.map { .trip($0.id) }
        case "personTown": page = content.towns.first.map { .town($0.id) }
        default: break
        }
    }
    #endif

    // MARK: - Scrolling and turning

    private func follow(_ offset: CGFloat) {
        // Past the map nothing depends on it, and nothing is drawn again.
        let kept = min(offset, PersonMap.height)
        if scroll.offset != kept { scroll.offset = kept }
        let next: Stage = offset >= headerEnd - 1 ? .pinned : offset >= nameEnd ? .named : offset >= PersonMap.height ? .page : .map
        if next != stage { stage = next }
    }

    private func neighbour(_ step: Int) -> PersonSide? {
        guard let index = sides.firstIndex(of: side), sides.indices.contains(index + step) else { return nil }
        return sides[index + step]
    }

    private func turn(to next: PersonSide) {
        guard next != side else { return }
        side = next
        // Another page starts at its top. Above that, the map stays where it is.
        if stage == .pinned { position.scrollTo(y: headerEnd) }
    }

    /// The row a photo is in, on the page in front.
    private func row(of photo: Visit.ID) -> String {
        switch side {
        case .journal: content?.rowOfPhoto[photo] ?? ""
        case .cities: content?.towns.first { town in town.photos.contains { $0.id == photo } }?.rowID ?? ""
        case .together: photo.rawValue
        }
    }

    // MARK: - The pages

    @ViewBuilder
    private func rows(_ content: PersonContent) -> some View {
        switch side {
        case .journal:
            PersonJournal(content: content, photos: photos) { viewing = PhotoViewing(photos: content.photos, first: $0) } show: { show($0) } openTrip: { page = .trip($0) }
        case .cities:
            if !content.favourites.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Favourites").fontWeight(.semibold).frame(minHeight: Row.target).accessibilityAddTraits(.isHeader)
                    FavouritesStrip(spots: content.favourites) { content.faces[$0.place.id] }
                }
                .padding(.bottom, Space.large)
                .inPage()
            }
            PersonCities(content: content, photos: photos, viewing: $viewing) { page = .town($0) }
        case .together:
            PersonTogetherPage(content: content, photos: photos, viewing: $viewing, together: $together) { show($0) }
        }
    }

    @ViewBuilder
    private func subpage(_ page: Subpage) -> some View {
        switch page {
        case .shares: OwnSharesView()
        case .trip(let id):
            if let content, let trip = content.trip(id) { PersonTripPage(trip: trip, isMe: isMe) } else { Color.ground.ignoresSafeArea() }
        case .town(let id):
            if let content, let town = content.town(id) { PersonTownPage(town: town, isMe: isMe) } else { Color.ground.ignoresSafeArea() }
        }
    }

    private func show(_ spot: SharedSpot) {
        if !app.showOnMap(spot) { spotShown = spot }
    }

    // MARK: - Above the pages

    private var header: some View {
        let tie = app.social.tie(with: profile.id), isHidden = isHidden
        let isMuted = !isMe && !isHidden && app.social.isMuted(profile.id)
        return VStack(alignment: .leading, spacing: 0) {
            if hasMap {
                PersonMap(name: isMe ? "Your" : "\(profile.firstName)’s", dots: content?.dots, tint: tint, top: topInset, scroll: scroll, zoom: map) { showsMap = true }
            }
            VStack(alignment: .leading, spacing: Space.medium) {
                identity
                if isHidden { hiddenRow } else if !isMe, tie != .friend { answer(tie) }
                if app.social.noticesQuestion?.id == profile.id { NoticesQuestion() }
                if isMuted { muted }
                if opens, !news.isEmpty { newsRow.fades() }
                if opens, let content, !content.towns.isEmpty { TownStampRow(towns: content.towns.map { .init(id: $0.id, name: $0.name, facts: $0.facts) }) { page = .town($0) }.fades() }
                // Once read, or what comes in above would move them away from under a finger.
                if opens, loaded != nil { actions(isMuted: isMuted).fades() }
            }
            .padding(.bottom, Space.medium)
            .inPage()
        }
        .motion(Motion.move, value: tie)
        .motion(Motion.move, value: isMuted)
        .motion(Motion.move, value: isHidden)
        .motion(Motion.move, value: hasMap)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            PersonMark(profile.displayName, picture: (isMe ? app.social.picture : content?.page.profile.avatarPath) ?? profile.avatarPath, side: 96)
                // A rim of the page keeps the picture off the map.
                .padding(Space.half)
                .background(Color.ground, in: .circle)
                .padding(.leading, -Space.half)
                .padding(.top, hasMap ? -PersonMap.covered : Space.small)
                .padding(.bottom, Space.small)
            Text(isMe ? app.social.displayName : profile.displayName)
                .type(.display)
                .shrinksToFit(.display, lines: typeSize.isAccessibilitySize ? 3 : 2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("person-name")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { nameEnd = $0 }
            Text("@\(isMe ? app.social.handle : profile.handle)").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("person-handle")
            if opens, let aboutLine {
                Text(aboutLine).fixedSize(horizontal: false, vertical: true).padding(.top, Space.half).accessibilityIdentifier("person-about")
            }
            if opens, let content, !content.summary.isEmpty {
                Facts(content.summary).type(.sub).padding(.top, Space.half).accessibilityIdentifier("person-summary").fades()
            }
        }
    }

    // MARK: - What is new, and where they have been

    /// "2 new since Friday", with the photos. It pages through them in the order they came.
    private var newsRow: some View {
        Button { viewing = PhotoViewing(photos: news, first: news[0].id) } label: {
            HStack(spacing: Space.half) {
                ForEach(news.suffix(3)) { photo in
                    MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.small).frame(width: 36, height: 48)
                }
                Text(newsLine).fontWeight(.semibold).multilineTextAlignment(.leading).padding(.leading, Space.small)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(newsLine)
        .accessibilityHint("Opens the photos")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("person-news")
    }

    private var newsLine: String {
        guard let lastLook else { return "" }
        return "\(news.count) new \(app.since(lastLook))"
    }

    /// Their own line about themselves.
    private var aboutLine: String? {
        let line = isMe ? app.social.me?.about : content?.page.profile.about ?? profile.about
        return line.flatMap { $0.isEmpty ? nil : $0 }
    }

    @ViewBuilder
    private func answer(_ tie: SocialModel.Tie) -> some View {
        switch tie {
        case .askedMe:
            RequestAnswers(profile: profile)
        case .stranger:
            if app.social.blocked.contains(where: { $0.id == profile.id }) {
                WideButton("Unblock", isBusy: isUnblocking) {
                    isUnblocking = true
                    Task {
                        await app.social.unblock(profile.id)
                        isUnblocking = false
                    }
                }
                .accessibilityIdentifier("person-unblock")
            } else if app.social.askedRecently.contains(profile.id) {
                Text("You asked \(profile.firstName) this week already. They can add you.")
                    .foregroundStyle(Color.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink(value: FriendsRoute.invite) { WideLabel("Show your code") }
                    .prominentAction()
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("person-show-code")
            } else {
                WideButton("Add friend") {
                    asked += 1
                    Task { await app.social.ask(profile) }
                }
                .accessibilityIdentifier("add-friend")
            }
        case .askedByMe:
            HStack {
                Text("Asked to be friends").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("person-asked")
                Spacer(minLength: Space.medium)
                Button("Cancel") { Task { await app.social.remove(profile.id) } }
                    .buttonStyle(.quietCapsule)
            }
        case .friend:
            EmptyView()
        }
    }

    /// Why nothing of theirs is in the feed, and the way back.
    private var muted: some View {
        HStack {
            Text("Muted").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("person-muted")
            Spacer(minLength: Space.medium)
            Button("Unmute") { Task { await app.social.setMuted(false, profile.id) } }
                .buttonStyle(.quietCapsule)
                .accessibilityIdentifier("person-unmute")
        }
        .fades()
    }

    /// Reported, and why there is nothing here.
    private var hiddenRow: some View {
        HStack {
            Text("Hidden").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("person-hidden")
            Spacer(minLength: Space.medium)
            Button("Show") { Task { await app.social.unhide(profile.id) } }
                .buttonStyle(.quietCapsule)
                .accessibilityLabel("Show \(profile.firstName)")
                .accessibilityIdentifier("person-show")
        }
        .fades()
    }

    // MARK: - Three things to do

    @ViewBuilder
    private func actions(isMuted: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.small))
        GlassGroup {
            layout {
                if isMe {
                    action("Edit profile", "pencil", "own-edit") { isEditing = true }
                    action("Favourites", "heart", "own-favourites") { together = .favourites }
                    action("Shared visits", "eye", "own-shares") { page = .shares }
                } else {
                    let rings = app.social.hasBell(profile.id)
                    action("Make a plan", "calendar.badge.plus", "person-plan") { together = .newPlan(PlanStart(friends: [profile.id])) }
                    action("Leave a note", "envelope", "person-note") { picksSpot = true }
                    action("Notify me", rings ? "bell.fill" : "bell", "person-bell", isOn: rings) {
                        self.rings += 1
                        Task { await app.social.setBell(!rings, profile.id) }
                    }
                    .disabled(isMuted)
                    .opacity(isMuted ? 0.4 : 1)
                    .accessibilityValue(rings ? "On" : "Off")
                    .accessibilityHint(isMuted ? "Unmute them first" : "Tells you when they share a visit")
                    .accessibilityAddTraits(rings ? .isSelected : [])
                }
            }
        }
    }

    private func action(_ title: String, _ symbol: String, _ identifier: String, isOn: Bool = false, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            if typeSize.isAccessibilitySize {
                ActionRow(symbol: symbol, title: title)
            } else {
                VStack(spacing: Space.small) {
                    Image(systemName: symbol)
                        .type(.title)
                        .fontWeight(.regular)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundStyle(tint.color)
                        .swapsSymbol(symbol)
                        .frame(width: 56, height: 56)
                        .floatingSurface(in: .circle, isInteractive: true, tint: isOn ? tint : nil)
                    Text(title).font(TextRole.sub.font).multilineTextAlignment(.center).lineLimit(2)
                }
                .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .top)
                .padding(.vertical, Space.half)
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}

/// The user's own page, as friends see it. It is changed from here too.
struct OwnPersonView: View {
    /// A place was opened on the map: whatever lies over the map goes.
    var leave: () -> Void = {}
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if let profile = app.social.ownProfile { PersonView(profile: profile) } else { Color.ground.ignoresSafeArea() }
        }
        .onChange(of: app.placeToShow) { _, place in if place != nil { leave() } }
    }
}
