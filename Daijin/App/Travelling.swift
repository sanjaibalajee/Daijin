import DaijinCore
import Foundation

/// Where the user lives, by `Town.ID`. Kept on this iPhone, and forgotten with
/// everything else by an erase.
enum HomeTowns {
    private static let key = "homeTowns"

    static var remembered: [Town.ID] {
        get {
            #if DEBUG
            if JournalDebug.isTesting { return [] }
            #endif
            return (UserDefaults.standard.stringArray(forKey: key) ?? []).map { Town.ID($0) }
        }
        set {
            #if DEBUG
            if JournalDebug.isTesting { return }
            #endif
            UserDefaults.standard.set(newValue.map(\.rawValue), forKey: key)
        }
    }

    /// Everything was erased.
    static func forget() { UserDefaults.standard.removeObject(forKey: key) }
}

extension AppModel {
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
