import DaijinCore
import Foundation

// The user's own list of close friends, what they want to be told, and the
// account the moderator stopped.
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
        await ownShares().contains(where: \.isClose)
    }

    /// Whether a visit can be for close friends, and who sees it is worth asking.
    var offersAudience: Bool { phase == .ready && !isSuspended }

    // MARK: - Notices

    /// Which kinds the user is told about, and the quiet hours. Kept here at
    /// once, and sent to the server, which holds to it for pushes.
    func setNoticeChoices(_ choices: NoticeChoices) async {
        guard let line else { return }
        var choices = choices
        choices.timeZone = TimeZone.current.identifier
        do {
            try await line.sync.setNoticeChoices(choices)
        } catch {
            app?.problem = "That wasn’t kept. Try again."
        }
        await reload()
    }

    // MARK: - Stopped by the moderator

    /// The server takes nothing from this account and shows it nobody. It can
    /// still be read, signed out of and deleted.
    var isSuspended: Bool { phase == .ready && me?.isSuspended == true }
}
