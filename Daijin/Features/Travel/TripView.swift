import DaijinCore
import SwiftUI

/// A trip, read like the journal it is: its name, the photo it is remembered
/// by, the way from stop to stop, and then day by day what they had and with
/// whom. At its end the friends who were there, and what it cost, which only
/// the user ever sees.
struct TripView: View {
    /// Any visit of the trip will do: the first one may change.
    var id: Trip.ID
    /// Closes whatever covers the map, before it shows something.
    var close: () -> Void = {}
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: Loaded?
    @State private var hasFailed = false
    @State private var friends: [Traveller] = []
    @State private var viewing: PhotoViewing?
    @State private var sheet: Sheet?
    @Namespace private var photos

    /// What one read of the two files found. Replaced as a whole.
    private struct Loaded: Equatable {
        /// `nil` when it is no trip any more.
        var story: TripStory?
        var spent = SpendingTotal.zero
    }

    private enum Sheet: Identifiable {
        case edit(TripStory), share(TripStory)

        var id: String {
            switch self {
            case .edit: "edit"
            case .share: "share"
            }
        }
    }

    private struct Traveller: Identifiable, Equatable {
        var person: SocialProfile
        /// In one of the same towns on one of the same days.
        var wasThere: Bool
        /// Where they have been too: "Goa".
        var towns: [String]
        var id: SocialProfile.ID { person.id }
    }

    private struct LoadKey: Equatable {
        var journal: Int
        var ledger: Int
    }

    private struct FriendsKey: Equatable {
        var trip: Trip?
        var friends: Int
        var phase: SocialModel.Phase
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let story = loaded?.story {
                    heading(story)
                    cover(story)
                    TravelMapBand(map: TravelMap(story)) { show(Place.ID($0), in: story) }
                    ForEach(story.days) { day in
                        TripDayView(day: day, namespace: photos) { photo in
                            viewing = PhotoViewing(photos: story.entries.map(\.row).viewed(), first: photo)
                        }
                        .padding(.horizontal, Space.page)
                        .padding(.top, Space.extraLarge)
                    }
                    ending
                }
            }
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .pageGround()
        #if DEBUG
        .defaultScrollAnchor(JournalDebug.startsAtEnd ? .bottom : .top)
        #endif
        .overlay {
            if let loaded, loaded.story == nil {
                CatNote("This trip isn’t there any more", .emptyBox).accessibilityIdentifier("trip-empty")
            }
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .navigationTitle(loaded?.story?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // The name is the heading.
        .toolbar(removing: .title)
        .toolbar { if let story = loaded?.story { tools(story) } }
        .task(id: LoadKey(journal: app.journalRevision, ledger: app.revision)) { await load() }
        .task(id: FriendsKey(trip: loaded?.story?.trip, friends: app.social.revision, phase: app.social.phase)) { await loadFriends() }
        .photoViewer($viewing, in: photos)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .edit(let story): TripEditor(story: story)
            case .share(let story): TripShareView(story: story)
            }
        }
    }

    @ToolbarContentBuilder
    private func tools(_ story: TripStory) -> some ToolbarContent {
        if !story.photos.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share a picture", systemImage: "square.and.arrow.up") { sheet = .share(story) }
                    .accessibilityIdentifier("trip-share")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Name and cover", systemImage: "pencil") { sheet = .edit(story) }.accessibilityIdentifier("trip-edit")
                if let town = story.trip.towns.first {
                    Button("Show on the map", systemImage: "map") {
                        close()
                        app.showTown(town)
                    }
                    .accessibilityIdentifier("trip-on-map")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .accessibilityIdentifier("trip-more")
        }
    }

    // MARK: - How it opens

    private func heading(_ story: TripStory) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(story.name).type(.display).fixedSize(horizontal: false, vertical: true)
            Facts([
                // A name of the user's own may not say where it was.
                story.look.name == nil ? nil : story.trip.name,
                TravelWords.dates(story.trip), TravelWords.days(story.trip.dayCount), Counted.places(story.trip.placeCount),
            ])
            .type(.sub)
        }
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.medium)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("trip-heading")
    }

    /// As large as the page. With only a photo or two the days show them soon enough.
    @ViewBuilder
    private func cover(_ story: TripStory) -> some View {
        if story.photos.count > 2, let photo = [story.cover].compactMap(\.self).viewed().first {
            TravelPhoto(photo: photo) { viewing = PhotoViewing(photos: story.entries.map(\.row).viewed(), first: photo.id) }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.large)
        }
    }

    // MARK: - How it ends

    private var ending: some View {
        VStack(alignment: .leading, spacing: 0) {
            let there = friends.filter(\.wasThere), others = friends.filter { !$0.wasThere }
            if !there.isEmpty {
                GroupHeading("There on the same days")
                ForEach(there) { row($0) }
            }
            if !others.isEmpty {
                GroupHeading("Have been there too")
                ForEach(others) { row($0) }
            }
            cost
            if !typeSize.isAccessibilitySize {
                CatMotion(.walk).frame(width: 132).frame(maxWidth: .infinity).padding(.top, Space.extraLarge * 2)
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.medium)
    }

    private func row(_ friend: Traveller) -> some View {
        TravellerRow(person: friend.person, words: TravelWords.list(friend.towns)) {
            close()
            app.social.show(friend.person)
        }
    }

    /// The ledger's own total for these visits, as a place's is made. A payment
    /// that stands behind no visit isn't in it, so it says whose cost it is.
    @ViewBuilder
    private var cost: some View {
        if app.showsAmountsOutsideMoney, let spent = loaded?.spent, spent.confirmed.minorUnits > 0 || spent.awaiting.minorUnits > 0 {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your visits cost").type(.sub)
                if spent.confirmed.minorUnits > 0 { Text(spent.confirmed.formatted()).type(.title).monospacedDigit() }
                if spent.awaiting.minorUnits > 0 { Text("\(spent.awaiting.formatted()) not counted yet").type(.sub).monospacedDigit() }
            }
            .padding(.top, Space.extraLarge)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Only you see this")
            .accessibilityIdentifier("trip-cost")
        }
    }

    // MARK: - Doing

    private func show(_ place: Place.ID, in story: TripStory) {
        guard story.entries.contains(where: { $0.row.place?.id == place }) else { return }
        close()
        app.showPlace(place)
    }

    private func load() async {
        guard let journal = app.journal, let ledger = app.store else { return }
        do {
            let records = try await journal.records(), travels = try await app.travels(records: records), trips = travels.trips
            // Since the page was opened an earlier visit may have become the first.
            let known = loaded?.story.map { Set($0.trip.stops.map(\.id)) } ?? []
            let trip = trips.first { $0.id == id } ?? trips.first { $0.stops.contains { $0.id == id || known.contains($0.id) } }
            var next = Loaded()
            if let trip, let story = try await journal.stories(of: [trip], records: records).first {
                next.story = story
                next.spent = try await ledger.visitSpending(for: story.visitIDs)
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            let isFirst = loaded == nil
            withAnimation(isFirst ? nil : Motion.gentle(Motion.move)) { loaded = next }
            guard let story = next.story else { return }
            // Only the one the Journal offers. An older one needn't be written down.
            if !story.look.isSeen, travels.justBack(on: app.clock)?.id == story.id { await app.sawTrip(story.trip) }
            #if DEBUG
            if isFirst {
                switch TravelDebug.takesSheet() {
                case "edit": sheet = .edit(story)
                case "share": sheet = .share(story)
                default: break
                }
            }
            #endif
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The trip", isBlank: loaded == nil)
        }
    }

    private func loadFriends() async {
        guard let trip = loaded?.story?.trip else { return }
        let towns = trip.towns
        let found = await app.friendsTravels().compactMap { friend -> Traveller? in
            let shared = towns.filter { town in friend.travels.towns.contains { $0.id == town.id } }
            guard !shared.isEmpty else { return nil }
            return Traveller(person: friend.person, wasThere: friend.wasThere(on: trip), towns: shared.map(\.name))
        }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.fade) { friends = found }
    }
}

extension FriendTravels {
    /// They shared a visit in one of its towns on one of its days, whether they
    /// were travelling or live there.
    func wasThere(on trip: Trip) -> Bool {
        let calendar = Calendar.current
        return trip.days.contains { day in
            day.towns.contains { town in
                travels.towns.first { $0.id == town.id }?.stops.contains { calendar.isDate($0.clock, inSameDayAs: day.date) } ?? false
            }
        }
    }
}

// MARK: - A day

/// One day of a trip: "Day 1 · Goa", and its visits as they came. Photos stand
/// in twos, one a little lower than the other, or alone to one side.
struct TripDayView: View {
    var day: TripStory.Day
    var namespace: Namespace.ID
    var onPhoto: (Visit.ID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// What stands together on the page.
    private enum Block: Identifiable {
        case line(TripStory.Entry)
        case one(TripStory.Entry, isTrailing: Bool)
        case two(TripStory.Entry, TripStory.Entry)

        var id: Visit.ID {
            switch self {
            case .line(let entry), .one(let entry, _), .two(let entry, _): entry.id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            VStack(alignment: .leading, spacing: 2) {
                Text(["Day \(day.number)", TravelWords.list(day.towns.map(\.name))].joined(separator: " · "))
                    .type(.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).type(.sub)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("trip-day")
            ForEach(blocks) { block in
                switch block {
                case .line(let entry): line(entry)
                case .one(let entry, let isTrailing): one(entry, isTrailing: isTrailing)
                case .two(let first, let second): two(first, second)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Photos next to each other in the day go two and two. Of an odd number
    /// the first stands alone, and every other day on the other side.
    private var blocks: [Block] {
        var blocks: [Block] = [], run: [TripStory.Entry] = []
        func end() {
            var rest = run[...]
            if !rest.count.isMultiple(of: 2) { blocks.append(.one(rest.removeFirst(), isTrailing: day.number.isMultiple(of: 2))) }
            while rest.count > 1 { blocks.append(.two(rest.removeFirst(), rest.removeFirst())) }
            run = []
        }
        for entry in day.entries {
            if entry.row.visit.moment != nil { run.append(entry) } else {
                end()
                blocks.append(.line(entry))
            }
        }
        end()
        return blocks
    }

    private func one(_ entry: TripStory.Entry, isTrailing: Bool) -> some View {
        cell(entry)
            .containerRelativeFrame(.horizontal) { width, _ in
                let page = min(width, 640) - Space.page * 2
                return typeSize.isAccessibilitySize ? page : page * 0.78
            }
            .frame(maxWidth: .infinity, alignment: isTrailing ? .trailing : .leading)
    }

    private func two(_ first: TripStory.Entry, _ second: TripStory.Entry) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.large))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.row))
        return layout {
            cell(first)
            // Laid down by hand, not set in a grid.
            cell(second).padding(.top, isLarge ? 0 : Space.extraLarge + Space.small)
        }
    }

    @ViewBuilder
    private func cell(_ entry: TripStory.Entry) -> some View {
        if let photo = [entry.row].viewed().first {
            VStack(alignment: .leading, spacing: Space.small) {
                TravelPhoto(photo: photo, namespace: namespace) { onPhoto(entry.id) }
                NavigationLink { VisitPage(visitID: entry.id) } label: {
                    TripCaption(entry: entry).frame(maxWidth: .infinity, minHeight: Row.target, alignment: .topLeading).contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens the visit")
                .accessibilityIdentifier("trip-visit")
            }
        }
    }

    private func line(_ entry: TripStory.Entry) -> some View {
        NavigationLink { VisitPage(visitID: entry.id) } label: {
            HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Space.medium) {
                IconSlot(entry.row.place?.category.symbol ?? "mappin", tint: entry.row.place?.category.tint ?? .stone)
                TripCaption(entry: entry)
            }
            .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Opens the visit")
        .accessibilityIdentifier("trip-visit")
    }
}

/// Where it was; then what they had, with whom, and when. The day stands above.
private struct TripCaption: View {
    var entry: TripStory.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.row.placeName).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            if !told.isEmpty { Text(told).type(.sub).fixedSize(horizontal: false, vertical: true) }
            Text(entry.row.visit.shownStart.formatted(date: .omitted, time: .shortened)).type(.sub).monospacedDigit()
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    /// "Prawn curry with Divya and Karthik"
    private var told: String {
        let company = entry.with.isEmpty ? "" : "with \(TravelWords.list(entry.with))"
        let words = [entry.row.visit.note, company].filter { !$0.isEmpty }.joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
