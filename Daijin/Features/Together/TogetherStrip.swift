import DaijinCore
import SwiftUI

/// Above the tab bar on the map: a note that just opened, or on its own day
/// the plan, "Dinner tonight · Amethyst".
struct TogetherStrip: View {
    enum Content: Equatable {
        case note(NoteItem)
        case plan(PlanItem)

        /// What there is to show now. `nil` leaves the room to today's round.
        init?(_ app: AppModel) {
            let social = app.social
            if let note = TogetherLines.fresh(social.notes, read: social.keeper.read(inSample: app.isDemo)).first {
                self = .note(note)
            } else if let plan = PlanItem.today(among: social.plans, now: social.clock, calendar: app.calendar) {
                self = .plan(plan)
            } else {
                return nil
            }
        }

        var page: TogetherRoute {
            switch self {
            case .note(let note): .note(note.id)
            case .plan(let plan): .plan(plan.id)
            }
        }
    }

    var content: Content
    var open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.small) {
                PersonMarks(people, side: 28)
                Text(title).fontWeight(.semibold) + Text(detail.map { " · \($0)" } ?? "").foregroundStyle(Color.secondaryInk)
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .padding(.leading, Space.small)
            .padding(.trailing, Space.medium)
            .frame(minHeight: Row.target)
            .contentShape(.capsule)
            .floatingSurface(isInteractive: true)
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Text(spoken) }
        .accessibilityLabel(spoken)
        .accessibilityIdentifier(identifier)
        .task(id: spot) { await app.social.lookUp(spot?.applePlaceID) }
    }

    private var people: [SocialProfile] {
        switch content {
        case .note(let note): [note.person]
        case .plan(let plan): plan.going.filter { $0.id != app.social.me?.session.userID }
        }
    }

    private var spot: TogetherPlace? {
        switch content {
        case .note(let note): note.spot
        case .plan(let plan): plan.place?.spot
        }
    }

    private var title: String {
        switch content {
        case .note(let note): "\(note.person.firstName) left you a note"
        case .plan(let plan): app.planWords.title(plan.startsAt)
        }
    }

    private var detail: String? { spot.map { app.social.facts(SharedSpot($0)).name } }
    private var spoken: String { [title, detail].compactMap(\.self).joined(separator: ", ") }

    private var identifier: String {
        switch content {
        case .note: "note-strip"
        case .plan: "plan-strip"
        }
    }
}
