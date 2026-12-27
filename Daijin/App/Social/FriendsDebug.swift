#if DEBUG
import DaijinCore
import Foundation

/// Debug launch arguments for looking at a Friends screen without tapping there:
/// `-startTab friends`, and `-friendsScreen` with `people`, `search`, `person`,
/// `stranger`, `account`, `edit`, `shares`, `blocked`, `activity`, `invite`, `agreement`, `photo`,
/// `visit`, `spot` or `report`. `-friendsQuery text` types into the search.
/// `-friendsStep adult|agreement|name|earlier` signs in and opens that step.
enum FriendsDebug {
    static var screen: String? { UserDefaults.standard.string(forKey: "friendsScreen") }
    static var query: String { UserDefaults.standard.string(forKey: "friendsQuery") ?? "" }
    private static var step: String? { UserDefaults.standard.string(forKey: "friendsStep") }
    private static var isSpent = false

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
        case "stranger": (try? await social.find("nikhil"))?.first.map { [.people, .person($0)] }
        case "account", "edit": [.account]
        case "activity": [.activity]
        case "invite": [.people, .invite]
        case "shares": [.account, .shares]
        case "blocked": await blocked(social)
        case "alone": await alone(social)
        case "agreement": [.account, .agreement]
        default: nil
        }
    }

    /// The first day: no friends, and nobody who asked.
    private static func alone(_ social: SocialModel) async -> [FriendsRoute] {
        for id in social.friends.map(\.id) + social.incoming.map(\.profile.id) { _ = await Task { await social.remove(id) }.value }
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
