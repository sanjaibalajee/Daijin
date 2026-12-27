import DaijinCore
import SwiftUI

/// What a place offers with friends, on its sheet: a note that waits there, a
/// plan to go, and the two things to begin. Nothing without friends.
struct PlaceTogether: View {
    var place: Place
    /// Shut for good: what is there stays, and nothing new begins.
    var isClosed = false
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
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
                TogetherRow(person: app.face(of: plan), words: app.planWords.title(plan.startsAt), isNew: plan.needsAnswer, identifier: "place-plan") {
                    page = .plan(plan.id)
                }
                .fades()
            }
            if !isClosed, social.phase == .ready, !social.friends.isEmpty {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.large))
                layout {
                    begin("Make a plan", "calendar.badge.plus", "place-make-plan") { page = .newPlan(PlanStart(spots: [TogetherPlace(place)])) }
                    begin("Leave a note", "envelope", "place-leave-note") { page = .newNote(TogetherPlace(place)) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.move, value: waiting.map(\.id))
        .motion(Motion.move, value: plans.map(\.id))
        .togetherSheet($page)
    }

    private func begin(_ title: String, _ symbol: String, _ identifier: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: symbol).foregroundStyle(Color.secondaryInk).frame(minHeight: Row.target).contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(identifier)
    }
}
