import DaijinCore
import SwiftUI

/// What the two have to do with each other: plans and notes, the tables they
/// shared, where both go back to, and what of the friend's is new to the user.
struct PersonTogetherPage: View {
    var content: PersonContent
    var photos: Namespace.ID
    @Binding var viewing: PhotoViewing?
    @Binding var together: TogetherRoute?
    var show: (SharedSpot) -> Void
    @Environment(AppModel.self) private var app
    @State private var opened: Set<Stretch> = []

    /// What shows its first few and the rest when asked.
    private enum Stretch { case tables, both, new }

    private static let few = 4

    var body: some View {
        let shared = content.together
        if shared.isEmpty {
            PersonNote(line: "Nothing with \(content.page.profile.firstName) yet", art: .friendsTwo, identifier: "person-together-empty")
        }
        if !shared.plans.isEmpty { heading("Plans") }
        ForEach(shared.plans) { plan in
            TogetherRow(
                person: app.face(of: plan), words: app.words(for: plan), state: plan.isWaiting ? "Waiting" : nil, isNew: plan.needsAnswer,
                isOver: plan.isPast || plan.status == .cancelled || plan.myAnswer == .out, identifier: "person-plan-row"
            ) { together = .plan(plan.id) }
            .inPage()
        }
        if !shared.notes.isEmpty { heading("Notes") }
        ForEach(shared.notes) { note in
            TogetherRow(person: note.person, words: app.words(for: note), state: state(of: note), isNew: isNew(note), identifier: "person-note-row") {
                together = .note(note.id)
            }
            .inPage()
        }
        if !shared.wants.isEmpty { heading("Both want to go") }
        ForEach(shared.wants) { want in
            Button { together = .newPlan(PlanStart(friends: [content.page.profile.id], spots: [TogetherPlace(want.place)])) } label: {
                PlaceLine(symbol: want.place.category.symbol, name: want.place.name, detail: want.place.neighbourhood)
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Starts a plan to go there")
            .accessibilityIdentifier("person-want-row")
            .inPage()
        }
        if !shared.tables.isEmpty { heading("At the same table") }
        ForEach(first(shared.tables, .tables)) { table in
            PersonTableRow(table: table, photos: photos) { viewing = PhotoViewing(photos: table.photos, first: $0) } show: { show(table.spot) }.inPage()
        }
        more(shared.tables.count, .tables)
        if !shared.bothGoBack.isEmpty { heading("You both go back to") }
        ForEach(first(shared.bothGoBack, .both)) { place in
            PersonPlaceRow(place: place, identifier: "person-both") { show(place.spot) }.inPage()
        }
        more(shared.bothGoBack.count, .both)
        if !shared.newToMe.isEmpty { heading("New to you") }
        ForEach(first(shared.newToMe, .new)) { place in
            HStack(spacing: Space.small) {
                PersonPlaceRow(place: place, identifier: "person-new") { show(place.spot) }
                WantButton(isOn: place.visits.contains(where: \.item.isWantedByMe), place: place.facts.name) { isOn in Task { await want(isOn, place) } }
                    // The drawing ends where the page does.
                    .padding(.trailing, -9)
            }
            .inPage()
        }
        more(shared.newToMe.count, .new)
    }

    private func heading(_ title: String) -> some View { GroupHeading(title).inPage() }

    private func first<Item>(_ all: [Item], _ group: Stretch) -> [Item] {
        // One more than the few takes the room its button would.
        opened.contains(group) || all.count <= Self.few + 1 ? all : Array(all.prefix(Self.few))
    }

    @ViewBuilder
    private func more(_ count: Int, _ group: Stretch) -> some View {
        if count > Self.few + 1, !opened.contains(group) { MoreButton("All \(count)") { opened.insert(group) }.inPage() }
    }

    private func isNew(_ note: NoteItem) -> Bool {
        !note.isMine && note.state == .opened && !app.social.keeper.read(inSample: app.isDemo).contains(note.id)
    }

    private func state(of note: NoteItem) -> String? {
        if note.isMine { return note.isWaiting ? "Not sent yet" : note.state == .thanked ? "Read" : "Left there" }
        return note.state == .sealed ? "Sealed" : nil
    }

    /// Said of the newest visit there, and taken back from every one it was said of.
    private func want(_ isOn: Bool, _ place: PersonPlace) async {
        let there = place.visits.map(\.item)
        if isOn {
            if let newest = there.first { await app.social.setWant(true, on: newest) }
        } else {
            for item in there where item.isWantedByMe { await app.social.setWant(false, on: item) }
        }
    }
}

/// A table the two sat at: both photos beside each other, then where and when.
private struct PersonTableRow: View {
    var table: PersonTogether.Table
    var photos: Namespace.ID
    var open: (Visit.ID) -> Void
    var show: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            if !table.photos.isEmpty {
                HStack(spacing: Space.small) {
                    ForEach(table.photos.prefix(3)) { photo in
                        PersonThumb(photo: photo, photos: photos) { open(photo.id) }.frame(maxWidth: .infinity)
                    }
                    // One photo keeps to its half.
                    if table.photos.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
            Button(action: show) { VisitLines(name: table.name, time: table.time, detail: []) }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("person-table")
        }
        .padding(.top, Space.half)
        .padding(.bottom, Space.medium)
        .task(id: table.spot.appleID) { await app.social.lookUp(table.spot.appleID) }
    }
}
