import DaijinCore
import Foundation

/// Where the user lives, by `Town.ID`. Kept on this iPhone, and forgotten with
/// everything else by an erase.
enum HomeTowns {
    private static let key = "homeTowns"

    private static var defaults: UserDefaults {
        #if DEBUG
        // A test's homes stay beside its ledger.
        if let name = ProcessInfo.processInfo.environment["DAIJIN_TEST_LEDGER"] { return UserDefaults(suiteName: "uitests.\(name)") ?? .standard }
        #endif
        return .standard
    }

    static var remembered: [Town.ID] {
        get { (defaults.stringArray(forKey: key) ?? []).map { Town.ID($0) } }
        set { defaults.set(newValue.map(\.rawValue), forKey: key) }
    }

    /// Everything was erased.
    static func forget() { defaults.removeObject(forKey: key) }
}

extension AppModel {
    /// The homes the user named or picked at the first launch, and never a guess. For what has to be
    /// sure of the town, such as whether a shop's name can mean a place Daijin knows.
    ///
    /// - Parameter ledger: Whose homes. The sample person named none, and the user's own say nothing about them.
    func namedHomes(in ledger: LedgerKind = .personal) async -> [Town] {
        guard ledger == .personal, !homeTowns.isEmpty else { return [] }
        await loadAtlas()
        return homeTowns.compactMap(atlas.town)
    }

    /// The user's towns and trips, from their own journal.
    func travels() async throws -> Travels {
        guard let journal else { return .none }
        await loadAtlas()
        // The sample person lives where the sample says, not where the user does.
        return try await journal.travels(atlas: atlas, homes: isDemo ? [] : homeTowns.compactMap(atlas.town), calendar: calendar)
    }

    /// A friend's towns and trips, from what they shared.
    func travels(of page: FriendPage) async -> Travels {
        await loadAtlas()
        await loadCatalogue()
        return page.travels(atlas: atlas, calendar: calendar) { social.facts(SharedSpot($0)).coordinate }
    }
}
