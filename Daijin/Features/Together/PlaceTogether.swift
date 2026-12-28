import DaijinCore
import SwiftUI

/// What a place has with friends: what waits, then what can be begun.
struct PlaceTogether: View {
    var place: Place

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlaceWaiting(place: place)
            PlaceBeginning(place: place)
        }
    }
}

/// A note left for the user at a place, and a plan to go there. It is what
/// somebody waits with, so it stands above the photos. Nothing without either.
struct PlaceWaiting: View {
    var place: Place
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?

    var body: some View {
        let social = app.social, read = social.keeper.read(inSample: app.isDemo)
        let waiting = social.notes(waitingAt: place) + TogetherLines.fresh(social.notes, read: read).filter { $0.spot.isSame(as: place) }
        let plans = social.plans.filter { !$0.isPast && $0.status != .cancelled && $0.place?.spot.isSame(as: place) == true }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(waiting) { note in
                TogetherRow(person: note.person, words: "\(note.person.firstName) left you a note here", isNew: note.state == .opened, identifier: "place-note") {
                    page = .note(note.id)
                }
                .fades()
            }
            ForEach(plans) { plan in
                let news = app.news(on: plan)
                TogetherRow(person: app.face(of: plan), words: app.planWords.title(plan.startsAt), state: news, isNew: plan.needsAnswer || news != nil, identifier: "place-plan") {
                    page = .plan(plan.id)
                }
                .fades()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.move, value: waiting.map(\.id))
        .motion(Motion.move, value: plans.map(\.id))
        .togetherSheet($page)
    }
}

/// Going there with friends, or leaving one of them a line. Nothing without friends.
struct PlaceBeginning: View {
    var place: Place
    /// Shut for good: nothing new begins.
    var isClosed = false
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isClosed, app.social.phase == .ready, !app.social.friends.isEmpty {
                WrappingRow(spacing: Space.small) {
                    begin("Leave a note", "envelope", .rose, "place-leave-note") { page = .newNote(TogetherPlace(place)) }
                    begin("Make a plan", "calendar.badge.plus", .leaf, "place-make-plan") { page = .newPlan(PlanStart(spots: [TogetherPlace(place)])) }
                }
                .padding(.vertical, Space.half)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .togetherSheet($page)
    }

    private func begin(_ title: String, _ symbol: String, _ tint: Tint, _ identifier: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Label(title, systemImage: symbol).fontWeight(.semibold) }
            .buttonStyle(.quietCapsule(tint))
            .accessibilityIdentifier(identifier)
    }
}
