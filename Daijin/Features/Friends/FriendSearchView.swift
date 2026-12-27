import DaijinCore
import SwiftUI

/// Finds what friends shared: by what they had, the place, the area or town,
/// who it was, or the month. It looks on this iPhone alone.
struct FriendSearchView: View {
    @Environment(AppModel.self) private var app
    @State private var typed = ""
    @State private var search: FriendSearch?
    /// What friends had most, to start from.
    @State private var dishes: [Dish] = []
    /// Counts questions. Only the last one may answer.
    @State private var turn = 0
    @State private var result: Result?
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @FocusState private var isWriting: Bool
    @Namespace private var photos

    /// Apple stops answering whoever asks for too many at once.
    private static let mostNames = 40

    /// What was found, with everything a row prints.
    private struct Result {
        struct Row: Identifiable {
            var id: SharedVisit.ID
            var spot: SharedSpot
            var facts: SpotFacts
            /// "Asha", "Ghee dosa"
            var detail: String
        }

        var title: String
        var facts: [String]
        var friends: [SocialProfile]
        var photos: [ViewedPhoto]
        /// Visits without a photo.
        var rows: [Row]
        var isEmpty: Bool { friends.isEmpty && photos.isEmpty && rows.isEmpty }
    }

    private struct Shared: Equatable {
        var friends: Int
        /// Apple's answers bring names to look for.
        var answers: Int
    }

    private struct Question: Equatable {
        var typed: String
        var isReady: Bool
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let result { found(result) } else if typed.isEmpty { usual }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .scrollDismissesKeyboard(.immediately)
        .background(Color.ground)
        .overlay {
            if let result, result.isEmpty {
                CatNote("Nothing from friends like that", .confused, width: 120).accessibilityIdentifier("friend-search-empty")
            } else if let search, search.isEmpty, typed.isEmpty {
                CatNote("Nothing from friends yet", .friendsEmpty, width: 220).accessibilityIdentifier("friend-search-start")
            } else if search != nil, typed.isEmpty, dishes.isEmpty {
                CatNote("Look for a dish, a town or a friend", .letter).accessibilityIdentifier("friend-search-start")
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Dish, place, town or friend")
        .searchFocused($isWriting)
        .autocorrectionDisabled()
        .photoViewer($viewing, in: photos)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .task(id: Shared(friends: app.social.revision, answers: app.social.appleAnswers.count)) { await load() }
        .task(id: app.social.revision) { await lookUp() }
        .task(id: Question(typed: typed, isReady: search != nil)) { await ask() }
        #if DEBUG
        .onAppear { if typed.isEmpty { typed = FriendsDebug.query } }
        #endif
    }

    // MARK: - Before typing

    @ViewBuilder
    private var usual: some View {
        ForEach(dishes) { dish in
            Button {
                typed = dish.name
                isWriting = false
            } label: {
                FigureRow(name: dish.name, figure: "\(dish.visitCount)", icon: "fork.knife")
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(dish.name), \(Counted.visits(dish.visitCount))")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("friend-search-dish")
        }
    }

    // MARK: - What was found

    @ViewBuilder
    private func found(_ result: Result) -> some View {
        if !result.isEmpty {
            ForEach(result.friends) { PersonRow(profile: $0) }
            if !result.facts.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title).type(.title).fixedSize(horizontal: false, vertical: true)
                    Facts(result.facts).type(.sub)
                }
                .padding(.vertical, Space.small)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("friend-search-found")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half, alignment: .top), count: 3), spacing: Space.small) {
                ForEach(result.photos) { photo in
                    Button { viewing = PhotoViewing(photos: result.photos, first: photo.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail).photoSource(photo.id, in: photos)
                            Text(photo.author?.firstName ?? "").type(.sub).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Photo by \(photo.person ?? ""), \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("friend-search-photo")
                }
            }
            .padding(.top, Space.small)
            ForEach(result.rows) { row in
                Button { if !app.showOnMap(row.spot) { spotShown = row.spot } } label: {
                    PlaceLine(symbol: row.facts.category.symbol, name: row.facts.name, detail: row.detail)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("friend-search-row")
            }
        }
    }

    // MARK: - Doing

    private func load() async {
        // Apple answers one place after the other: a pause between them is waited for.
        if search != nil { do { try await Task.sleep(for: .milliseconds(250)) } catch { return } }
        await app.loadAtlas()
        await app.loadCatalogue()
        guard let items = await app.social.sharedByFriends() else {
            if app.social.phase == .ready, !Task.isCancelled { app.problem = "What friends shared couldn’t be read. Unlock your iPhone and try again." }
            return
        }
        // A place is named once, however often friends went.
        var known: [SharedPlace.ID: (SpotFacts, String?)] = [:]
        let shared = items.map { item in
            let (facts, town) = known[item.place.id] ?? {
                let facts = app.social.facts(SharedSpot(item))
                let named = (facts, facts.coordinate.flatMap(app.atlas.town(at:))?.name)
                known[item.place.id] = named
                return named
            }()
            return FriendSearch.Shared(item, place: facts.isNamed ? facts.name : nil, area: facts.area, town: town)
        }
        let (ready, usual) = await Self.build(shared, friends: app.social.shownFriends, calendar: app.calendar)
        guard !Task.isCancelled else { return }
        search = ready
        dishes = usual
        // Asked again, with what is there now.
        await ask()
    }

    /// Names that only Apple has: each is asked for once, the newest places first.
    private func lookUp() async {
        var asked: Set<String> = []
        for id in (await app.social.sharedByFriends() ?? []).compactMap(\.applePlaceID) where asked.insert(id).inserted {
            guard !Task.isCancelled, asked.count <= Self.mostNames else { return }
            await app.social.lookUp(id)
        }
    }

    private func ask() async {
        guard let search else { return }
        turn += 1
        let turn = turn
        let found = await Self.find(typed, in: search)
        guard !Task.isCancelled, self.turn == turn else { return }
        result = found.map(laidOut)
    }

    private func laidOut(_ found: FriendSearch.Found) -> Result {
        let photos = app.viewed(found.items), pictured = Set(photos.map(\.id))
        return Result(
            title: found.title,
            facts: found.items.isEmpty ? [] : [
                Counted.visits(found.items.count), Counted.places(found.placeCount), found.personCount == 1 ? "1 friend" : "\(found.personCount) friends",
            ],
            friends: found.friends, photos: photos,
            rows: found.items.filter { !pictured.contains($0.photoID) }.map { item in
                let spot = SharedSpot(item)
                return .init(
                    id: item.id, spot: spot, facts: app.social.facts(spot),
                    detail: [item.author.firstName, item.visit.note].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
                )
            }
        )
    }

    /// Away from the keyboard, as in the journal.
    @concurrent
    private nonisolated static func build(_ shared: [FriendSearch.Shared], friends: [SocialProfile], calendar: Calendar) async -> (FriendSearch, [Dish]) {
        let search = FriendSearch(shared, friends: friends, calendar: calendar)
        return (search, search.usual())
    }

    @concurrent
    private nonisolated static func find(_ typed: String, in search: FriendSearch) async -> FriendSearch.Found? { search.find(typed) }
}
