import DaijinCore
import SwiftUI

/// One person: the four places they like most, their photos, then their places. Someone who isn't a friend
/// shows their name and what can be done about it, and nothing else.
struct PersonView: View {
    var profile: SocialProfile
    @Environment(AppModel.self) private var app
    @State private var page: FriendPage?
    @State private var common: InCommon?
    @State private var showsAllPlaces = false
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @State private var favourites: [TogetherPlace] = []
    @State private var together: TogetherRoute?
    @Namespace private var photos

    private static let fewPlaces = 4
    /// Of what the two have in common. The rest is in Places.
    private static let fewCommon = 3

    private struct LoadKey: Equatable {
        var friends: Int
        var journal: Int
    }

    var body: some View {
        let tie = app.social.tie(with: profile.id), isMuted = app.social.isMuted(profile.id)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                header
                if tie != .friend { answer(tie) }
                if isMuted { muted }
                if tie == .friend {
                    Button { together = .newPlan(PlanStart(friends: [profile.id])) } label: { ActionRow(symbol: "calendar.badge.plus", title: "Make a plan") }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("person-plan")
                }
                if let page, tie == .friend {
                    if !favourites.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            heading("Favourites")
                            FavouritesStrip(spots: favourites) { spot in
                                page.visits.first { TogetherPlace($0).isSame(as: spot) && $0.moment != nil }?.moment
                            }
                        }
                        .fades()
                    }
                    grid(page.visits)
                    if let common, !common.isEmpty { inCommon(common, page) }
                    places(page.places.filter { !namedAbove.contains($0.id) }, isRest: !namedAbove.isEmpty)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .motion(Motion.move, value: tie)
            .motion(Motion.move, value: showsAllPlaces)
            .motion(Motion.move, value: isMuted)
            .motion(Motion.move, value: page?.visits.map(\.id))
            .motion(Motion.move, value: common)
            .motion(Motion.fade, value: favourites)
        }
        .followsPhotoViewer(viewing)
        .background(Color.ground)
        .navigationTitle(profile.displayName)
        .navigationBarTitleDisplayMode(.inline)
        // Their name is the heading.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { PersonMenu(profile: profile, allowsRemoving: true) }
        }
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .togetherSheet($together)
        .sensoryFeedback(Haptic.cat, trigger: asked)
        .task(id: LoadKey(friends: app.social.revision, journal: app.journalRevision)) { await load() }
        #if DEBUG
        // `-friendsScreen common` stands at the end, where the places are.
        .defaultScrollAnchor(FriendsDebug.screen == "common" ? .bottom : .top)
        #endif
    }

    @State private var asked = 0

    private func load() async {
        let page = await app.social.page(of: profile.id)
        let mine = (try? await app.journal?.mapPins()) ?? []
        let favourites = await app.social.favourites(of: profile.id)
        guard !Task.isCancelled else { return }
        self.page = page
        self.favourites = favourites
        common = page.map { InCommon(theirs: $0.places, mine: mine) }
    }

    private var header: some View {
        HStack(spacing: Space.medium) {
            PersonMark(profile.displayName, picture: page?.profile.avatarPath ?? profile.avatarPath, side: 72)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .type(.display)
                    .shrinksToFit(.display)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("person-name")
                Facts(summary).type(.sub).accessibilityIdentifier("person-summary")
            }
        }
    }

    /// "@asha · 5 visits"
    private var summary: [String] {
        let count = page?.visits.count ?? 0
        guard app.social.tie(with: profile.id) == .friend, count > 0 else { return ["@\(profile.handle)"] }
        return ["@\(profile.handle)", count == 1 ? "1 visit" : "\(count) visits"]
    }

    @ViewBuilder
    private func answer(_ tie: SocialModel.Tie) -> some View {
        switch tie {
        case .askedMe:
            RequestAnswers(profile: profile)
        case .stranger:
            if app.social.blocked.contains(where: { $0.id == profile.id }) {
                WideButton("Unblock") { Task { await app.social.unblock(profile.id) } }
                    .accessibilityIdentifier("person-unblock")
            } else {
                WideButton("Add friend") {
                    asked += 1
                    Task { await app.social.ask(profile.id) }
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

    // MARK: - In common

    /// Named under "You both go back to" or "New to you", so not again under the places.
    private var namedAbove: Set<FriendPlace.ID> {
        guard let common else { return [] }
        return Set((common.bothGoBack.prefix(Self.fewCommon) + common.newToMe.prefix(Self.fewCommon)).map(\.id))
    }

    private func inCommon(_ common: InCommon, _ page: FriendPage) -> some View {
        VStack(alignment: .leading, spacing: Space.large) {
            if !common.bothGoBack.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    heading("You both go back to")
                    ForEach(common.bothGoBack.prefix(Self.fewCommon)) { row($0, identifier: "person-both") }
                }
            }
            if !common.newToMe.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    heading("New to you")
                    ForEach(common.newToMe.prefix(Self.fewCommon)) { place in
                        let there = page.visits.filter { $0.place.id == place.id }
                        HStack(spacing: Space.small) {
                            row(place, identifier: "person-new")
                            WantButton(isOn: there.contains(where: \.isWantedByMe), place: app.social.facts(SharedSpot(place)).name) { isOn in
                                Task { await want(isOn, there) }
                            }
                            // The drawing ends where the page does.
                            .padding(.trailing, -9)
                        }
                    }
                }
            }
        }
    }

    /// Said of the newest visit there, and taken back from every one it was said of.
    private func want(_ isOn: Bool, _ there: [FeedItem]) async {
        if isOn {
            if let newest = there.first { await app.social.setWant(true, on: newest) }
        } else {
            for item in there where item.isWantedByMe { await app.social.setWant(false, on: item) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).frame(minHeight: Row.target).accessibilityAddTraits(.isHeader)
    }

    /// A place of theirs, which opens on the map.
    private func row(_ place: FriendPlace, identifier: String) -> some View {
        let spot = SharedSpot(place)
        return Button { if !app.showOnMap(spot) { spotShown = spot } } label: { FriendPlaceRow(facts: app.social.facts(spot), visits: place.visitCount) }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Shows the place on the map")
            .accessibilityIdentifier(identifier)
            .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
    }

    @ViewBuilder
    private func grid(_ visits: [FeedItem]) -> some View {
        let viewed = app.viewed(visits)
        if viewed.isEmpty {
            Text("Nothing shared yet").foregroundStyle(Color.secondaryInk)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
                ForEach(viewed) { photo in
                    Button { viewing = PhotoViewing(photos: viewed, first: photo.id) } label: {
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                    }
                    .buttonStyle(.plain)
                    .photoSource(photo.id, in: photos)
                    .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("person-photo")
                }
            }
        }
    }

    @ViewBuilder
    private func places(_ places: [FriendPlace], isRest: Bool) -> some View {
        if !places.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    heading(isRest ? "Other places" : "Places")
                    Spacer(minLength: Space.medium)
                    if !showsAllPlaces, places.count > Self.fewPlaces + 1 {
                        Button { showsAllPlaces = true } label: {
                            Text("All \(places.count)")
                                .foregroundStyle(Color.secondaryInk)
                                .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(minHeight: Row.target)
                ForEach(showsAllPlaces || places.count <= Self.fewPlaces + 1 ? places : Array(places.prefix(Self.fewPlaces))) { place in
                    row(place, identifier: "person-place")
                }
            }
        }
    }
}

/// What kind of place, its name, and where.
private struct FriendPlaceRow: View {
    var facts: SpotFacts
    var visits: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.medium) {
            IconSlot(facts.category.symbol)
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
            line {
                Text(facts.name).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(visits > 1 ? "\(visits) visits" : facts.area ?? "").type(.sub).lineLimit(1)
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
