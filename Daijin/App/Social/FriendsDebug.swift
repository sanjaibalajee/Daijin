#if DEBUG
import DaijinCore
import Foundation

/// Debug launch arguments for looking at a Friends screen without tapping there:
/// `-startTab friends`, and `-friendsScreen` with `people`, `search`, `person`,
/// `stranger`, `account`, `edit`, `shares`, `close` (the close friends), `suspended`, `blocked`, `activity`, `invite`, `scan` (see `ScanDebug`), `agreement`, `photo`,
/// `visit`, `spot`, `report`, `muted` (somebody's page, muted),
/// `hidden` (whom the user reported), `hiddenPerson` (the page of one of them), `signInLinks`
/// (signed out, with made-up pages of a publisher), `own` (the user's own page),
/// `friendSearch` (what friends shared; `-friendsQuery dosa` types into it), one side of Asha's
/// page, or with `-friendsQuery Meera` of Meera's: `common` (Together), `personCities`, `personMap`
/// (full screen), `personTrip` or `personTown`, `table` (the feed at a shared table;
/// `-friendsQuery Nila` takes the one with that name at it), `find`, `plans` (everything of Together), or one page of it: `plan` (one that
/// waits for an answer), `planNew`, `note` (sealed), `noteNew`, `noteOpen` (opens as it is looked
/// at), `reply` or `favourites`. `-friendsQuery text` types into the search.
/// `-friendsStep adult|agreement|name|earlier` signs in and opens that step.
enum FriendsDebug {
    static var screen: String? { UserDefaults.standard.string(forKey: "friendsScreen") }
    static var query: String { UserDefaults.standard.string(forKey: "friendsQuery") ?? "" }
    /// Pages for the sign-in, whatever this build has.
    static var pages: OwnerPages? {
        screen == "signInLinks" ? OwnerPages(policy: "example.org/privacy", terms: "example.org/terms", support: "help@example.org") : nil
    }
    private static var step: String? { UserDefaults.standard.string(forKey: "friendsStep") }
    private static var isSpent = false
    private static var isPageSpent = false
    private static var isPersonSpent = false

    static func begin(_ app: AppModel) {
        if UserDefaults.standard.string(forKey: "startTab") == "friends" { app.tab = .friends }
    }

    /// What Friends opens with, once.
    static func path(_ app: AppModel) async -> [FriendsRoute]? {
        let social = app.social
        if social.phase == .signedOut, step != nil, !isSpent {
            isSpent = true
            // Its own task: this one ends when the phase changes.
            await Task { await social.signIn() }.value
            return nil
        }
        guard social.phase == .ready, !isSpent else { return nil }
        isSpent = true
        while social.me == nil { try? await Task.sleep(for: .milliseconds(50)) }
        return switch screen {
        case "people", "search": [.people]
        case "person": social.friends.first.map { [.person($0)] }
        case "common", "personCities", "personMap", "personTrip", "personTown": asked(social).map { [.person($0)] }
        case "own": [.account, .own]
        case "friendSearch": [.people, .search]
        case "muted": await muted(social)
        case "hidden": await reported(social).map { _ in [.account, .hidden] }
        case "hiddenPerson": await reported(social).map { [.person($0)] }
        case "stranger": (try? await social.find("nikhil"))?.first.map { [.people, .person($0)] }
        case "account", "edit": [.account]
        case "activity": [.activity]
        case "plans": [.together]
        case "invite", "scan": [.people, .invite]
        case "shares": [.account, .shares]
        case "blocked": await blocked(social)
        case "close": [.account, .close]
        case "suspended": await suspended(social)
        case "alone": await alone(social)
        case "agreement": [.account, .agreement]
        default: nil
        }
    }

    /// The friend `-friendsQuery` names, or Asha.
    private static func asked(_ social: SocialModel) -> SocialProfile? {
        social.friends.first { !query.isEmpty && $0.displayName.localizedStandardContains(query) } ?? social.friends.first { $0.handle == "asha" }
    }

    /// The side of a person's page to open with, once.
    static func takePersonScreen() -> String? {
        guard !isPersonSpent else { return nil }
        isPersonSpent = true
        return screen
    }

    /// The page of Together that opens over Friends, once.
    static func page(_ app: AppModel) async -> TogetherRoute? {
        let social = app.social
        guard social.phase == .ready, !isPageSpent else { return nil }
        isPageSpent = true
        while social.me == nil { try? await Task.sleep(for: .milliseconds(50)) }
        // Plans, notes and favourites come with a read of their own.
        for _ in 0..<100 where social.sharedWants.isEmpty || social.favourites.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        return switch screen {
        case "plan": social.plansToAnswer.first.map { .plan($0.id) }
        case "planNew": .newPlan(social.sharedWants.first.map { PlanStart($0) } ?? PlanStart())
        case "note": social.notes.sealed.first.map { .note($0.id) }
        case "noteNew": social.notes.sealed.first.map { .newNote($0.spot) }
        case "noteOpen": social.notes.opened.first.map { .note($0.id) }
        case "reply": .replies(SampleFriends.visit(5), with: nil)
        case "favourites": .favourites
        default: nil
        }
    }

    /// The first day: no friends, and nobody who asked.
    private static func alone(_ social: SocialModel) async -> [FriendsRoute] {
        for id in social.friends.map(\.id) + social.incoming.map(\.profile.id) { _ = await Task { await social.remove(id) }.value }
        return []
    }

    private static func muted(_ social: SocialModel) async -> [FriendsRoute] {
        guard let first = social.friends.first else { return [] }
        await Task { await social.setMuted(true, first.id) }.value
        return [.person(first)]
    }

    /// Asha, or the friend `-friendsQuery` names, reported and so hidden.
    private static func reported(_ social: SocialModel) async -> SocialProfile? {
        guard let person = asked(social) else { return nil }
        await Task {
            _ = await social.report(.profile(person.id, reason: "Spam, or not who they say"), of: person)
            await social.reportClosed()
        }.value
        return person
    }

    /// What somebody sees after the owner stopped their account.
    private static func suspended(_ social: SocialModel) async -> [FriendsRoute] {
        if let server = social.line?.backend as? ScriptedSocial, let me = social.me { await server.suspend(me.session.userID) }
        await Task { await social.refresh() }.value
        return []
    }

    /// With somebody on the list.
    private static func blocked(_ social: SocialModel) async -> [FriendsRoute] {
        if let last = social.friends.last { _ = await Task { await social.block(last.id) }.value }
        return [.account, .blocked]
    }

    static var steps: [SocialModel.Step] {
        let all: [SocialModel.Step] = [.agreement, .name, .earlier]
        return switch step {
        case "agreement": Array(all.prefix(1))
        case "name": Array(all.prefix(2))
        case "earlier": all
        default: []
        }
    }
}
#endif
