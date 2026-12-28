#if DEBUG
import DaijinCore
import Foundation

/// Debug launch arguments for a plan as it is only after somebody did something,
/// over the sample's Friends: `-friendsScreen` with `planToday` (one's own, a few
/// hours ahead, with its quick answers), `planLeft` (Asha was asked and left),
/// `planSettled` (one's own, its place chosen), `planMoved` (Kabir changed the
/// time after the user's In) or `planRefused` (a line that wasn't accepted).
enum TogetherDebug {
    private static var isSpent = false

    /// The page that opens, once.
    static func page(_ app: AppModel) async -> TogetherRoute? {
        let social = app.social, screen = FriendsDebug.screen ?? ""
        guard !isSpent, ["planToday", "planLeft", "planSettled", "planMoved", "planRefused"].contains(screen) else { return nil }
        isSpent = true
        // Plans come with a read of their own.
        for _ in 0..<100 where social.plans.isEmpty || social.favourites.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        guard social.phase == .ready, let server = social.line?.backend as? ScriptedSocial else { return nil }
        // Its own task: the feed's ends when the feed draws anew.
        return await Task { await prepare(screen, social, server, app.calendar) }.value
    }

    private static func prepare(_ screen: String, _ social: SocialModel, _ server: ScriptedSocial, _ calendar: Calendar) async -> TogetherRoute? {
        let lunch = SharedPlan.ID(SocialPaths.uuid(named: "sample.plan.lunch"))
        switch screen {
        case "planMoved":
            guard let plan = social.plan(lunch) else { return nil }
            let moved = PlanDraft(
                id: lunch, startsAt: plan.startsAt + 2 * 3600, options: plan.options.map { .init(id: $0.id, spot: $0.spot) },
                people: plan.people.map(\.id).filter { $0 != plan.owner.id }
            )
            try? await SampleFriends.phone("kabir", on: server).send(.savePlan(moved))
            await social.refresh()
            return .plan(lunch)
        case "planRefused":
            await social.say("Kabir, you idiot", in: lunch)
            return .plan(lunch)
        default:
            let now = social.clock, friends = social.friends.filter { ["asha", "kabir"].contains($0.handle) }.map(\.id)
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now + 86_400
            let startsAt = screen == "planToday" ? min(now + 3 * 3600, max(midnight - 600, now + 300)) : midnight + 44 * 3600
            let spots = social.favourites.prefix(screen == "planToday" ? 1 : 2).map { SharedPlan.Option(spot: $0) }
            let draft = PlanDraft(startsAt: startsAt, options: Array(spots), people: friends)
            guard await social.save(draft).isKept else { return nil }
            if screen == "planLeft" {
                try? await SampleFriends.phone("asha", on: server).send(.leavePlan(draft.id))
                await social.refresh()
            }
            if screen == "planSettled", let first = draft.options.first { await social.settle(draft.id, on: first.id) }
            return .plan(draft.id)
        }
    }
}
#endif
