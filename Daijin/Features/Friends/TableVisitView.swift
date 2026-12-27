import DaijinCore
import SwiftUI

/// Several people's visits to one table, shown once: who was there, their
/// photos side by side, and the lines of the one in front.
struct TableVisitView: View {
    var group: FeedGroup
    var photos: Namespace.ID
    /// The photo in front in the viewer, which this row follows.
    var viewed: Visit.ID?
    /// Visits that came since the user last looked.
    var new: Set<SharedVisit.ID> = []
    var openPerson: (SocialProfile) -> Void
    /// Opens the photo of one of them.
    var open: (FeedItem) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var current: SharedVisit.ID?
    @State private var spotShown: SharedSpot?

    /// The rest of the width shows that there is another photo.
    private static let share: CGFloat = 0.88

    var body: some View {
        let front = group.items.first { $0.id == current } ?? group.items[0]
        // One place, and one name for it.
        let spot = SharedSpot(group.items[0]), facts = app.social.facts(spot)
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.small) {
                header(app.friendlyTime(front.visit.visitedAt))
                if !app.social.isMine(front) { PersonMenu(profile: front.author, visit: front.visit, spot: TogetherPlace(front)) }
            }
            .frame(minHeight: Row.target)
            pictures(facts)
            lines(front, spot, facts)
                .id(front.id)
                .fades()
        }
        .motion(Motion.fade, value: front.id)
        .onChange(of: viewed) { _, photo in
            if let item = group.items.first(where: { $0.photoID == photo }) { current = item.id }
        }
        .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("table")
    }

    // MARK: - Who

    private var friends: [SocialProfile] {
        group.items.filter { !app.social.isMine($0) }.map(\.author).reduce(into: []) { all, one in
            if !all.contains(where: { $0.id == one.id }) { all.append(one) }
        }
    }

    /// "Asha and Vikram", or "You and Asha" at the user's own table.
    private var names: String {
        let own = group.items.contains(where: app.social.isMine) ? ["You"] : []
        return (own + friends.map(\.firstName)).formatted(.list(type: .and))
    }

    private var isNew: Bool { group.items.contains { new.contains($0.id) } }

    @ViewBuilder
    private func header(_ time: String) -> some View {
        let label = HStack(spacing: Space.row) {
            PersonMarks(friends, side: 36)
            WhoAndWhen(name: names, time: time, isNew: isNew)
        }
        .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
        .contentShape(.rect)
        if friends.count == 1, let friend = friends.first {
            Button { openPerson(friend) } label: { label }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(names)
                .accessibilityValue(isNew ? "New" : "")
                .accessibilityHint("Opens their page")
                .accessibilityIdentifier("table-people")
        } else {
            Menu {
                ForEach(friends) { friend in Button(friend.displayName) { openPerson(friend) } }
            } label: {
                label
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(names)
            .accessibilityValue(isNew ? "New" : "")
            .accessibilityHint("Opens one of their pages")
            .accessibilityIdentifier("table-people")
        }
    }

    // MARK: - Photos

    private func pictures(_ facts: SpotFacts) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(group.items) { item in
                    if let moment = app.social.moment(of: item) {
                        Button { open(item) } label: { MomentPhoto(moment: moment, place: facts.name) }
                            .buttonStyle(.plain)
                            .photoSource(item.photoID, in: photos)
                            .containerRelativeFrame(.horizontal) { width, _ in width * Self.share }
                            .accessibilityLabel(app.social.isMine(item) ? "Your photo, \(facts.name)" : "Photo by \(item.author.firstName), \(facts.name)")
                            .accessibilityHint("Opens the photo")
                            .accessibilityIdentifier("friend-photo")
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        // The photos run to the screen's edges; the first one stands on the margin.
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.horizontal, -Space.page)
    }

    // MARK: - The one in front

    private func lines(_ item: FeedItem, _ spot: SharedSpot, _ facts: SpotFacts) -> some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.small))
        return line {
            Button { if !app.showOnMap(spot) { spotShown = spot } } label: {
                VisitLines(
                    name: facts.name,
                    detail: [app.social.isMine(item) ? "You" : item.author.firstName, item.visit.note, facts.area]
                )
            }
            .buttonStyle(PressableStyle())
            .accessibilityValue(app.friendlyTime(item.visit.visitedAt))
            .accessibilityHint("Shows the place on the map")
            .accessibilityIdentifier("friend-visit")
            // Nobody leaves a paw on their own visit.
            if !app.social.isMine(item) {
                VisitActions(item: item, place: facts.name)
                    .padding(typeSize.isAccessibilitySize ? .leading : .trailing, -9)
                    .padding(.top, -3)
            }
        }
    }
}
