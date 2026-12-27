import DaijinCore
import Foundation

/// When the user last looked at each friend's page, for "2 new since Friday".
/// Only on this iPhone, and nobody is told.
@MainActor
final class FriendLooks {
    private let defaults: UserDefaults
    private var sample: [String: Date] = [:]
    private static let key = "friends.looks"

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// The last look, and this one takes its place. `nil` for the first.
    func look(at id: SocialProfile.ID, now: Date, isSample: Bool) -> Date? {
        if isSample {
            // The sample was last looked at two days ago, so that it has something new to show.
            defer { sample[id.rawValue] = now }
            return sample[id.rawValue] ?? now.addingTimeInterval(-2 * 86_400)
        }
        var all = defaults.dictionary(forKey: Self.key) as? [String: Date] ?? [:]
        defer {
            all[id.rawValue] = now
            defaults.set(all, forKey: Self.key)
        }
        return all[id.rawValue]
    }

    /// Signed out: the next person has looked at nobody.
    func forget() { defaults.removeObject(forKey: Self.key) }
}
