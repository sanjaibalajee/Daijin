import DaijinCore
import SwiftUI

/// One person: their photos, then their places. Someone who isn't a friend
/// shows their name and what can be done about it, and nothing else.
struct PersonView: View {
    var profile: SocialProfile
    @Environment(AppModel.self) private var app
    @State private var page: FriendPage?
    @State private var showsAllPlaces = false
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @Namespace private var photos

    private static let fewPlaces = 4

    var body: some View {
        let tie = app.social.tie(with: profile.id)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                header
                if tie != .friend { answer(tie) }
                if let page, tie == .friend {
                    grid(page.visits)
                    places(page.places)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .motion(Motion.move, value: tie)
            .motion(Motion.move, value: showsAllPlaces)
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
        .task(id: app.social.revision) { page = await app.social.page(of: profile.id) }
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
                WideButton("Add friend") { Task { await app.social.ask(profile.id) } }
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
    private func places(_ places: [FriendPlace]) -> some View {
        if !places.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Places").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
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
                    let spot = SharedSpot(place)
                    Button { if !app.showOnMap(spot) { spotShown = spot } } label: { FriendPlaceRow(facts: app.social.facts(spot), visits: place.visitCount) }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Shows the place on the map")
                        .accessibilityIdentifier("person-place")
                        .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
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
