import DaijinCore
import Foundation

// The user's own list of close friends, and the account the moderator
// stopped.
extension SocialModel {
    // MARK: - Close friends

    func isClose(_ id: SocialProfile.ID) -> Bool { closeFriends.contains(id) }

    /// Puts a friend on the list, or takes them off. They never learn of it.
    @discardableResult
    func setClose(_ isClose: Bool, _ id: SocialProfile.ID) async -> Bool {
        guard let line else { return false }
        var isDone = false
        do {
            try await line.sync.setCloseFriend(id, isClose, now: clock)
            isDone = true
        } catch SocialError.notFound {
            app?.problem = "They’re no longer your friend here."
        } catch SocialError.offline {
            app?.problem = "Daijin couldn’t reach the server. Your list didn’t change."
        } catch {
            app?.problem = "Your list didn’t change. Try again."
        }
        await reload()
        return isDone
    }

    /// Whether anything is with close friends alone: taking somebody off the
    /// list then takes it back from them.
    func sharesWithCloseFriends() async -> Bool {
        // Also what was chosen for them and is still on its way.
        await ownShares().contains { $0.isClose || $0.visit?.audience == .closeFriends }
    }

    /// Whether a visit can be for close friends, and who sees it is worth asking.
    var offersAudience: Bool { phase == .ready && !isSuspended }

    // MARK: - Stopped by the moderator

    /// The server takes nothing from this account and shows it nobody. It can
    /// still be read, signed out of and deleted.
    var isSuspended: Bool { phase == .ready && me?.isSuspended == true }
}
