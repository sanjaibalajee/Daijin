import DaijinCore
import Foundation

// What a person's page and the friends list read beyond what `SocialModel`
// keeps for every screen.
extension SocialModel {
    /// The user as friends know them, for a page of their own.
    var ownProfile: SocialProfile? {
        me.map { SocialProfile(id: $0.session.userID, handle: $0.session.handle ?? "", displayName: $0.session.displayName ?? "", avatarPath: $0.avatarPath) }
    }

    func isMe(_ id: SocialProfile.ID) -> Bool { me?.session.userID == id }

    /// The user's own page, with what friends can see by now and nothing else.
    func ownPage() async -> FriendPage? {
        guard phase == .ready, let line else { return nil }
        return try? await line.store.ownPage(asOf: clock)
    }

    /// The user's own visits as friends see them, to find the tables shared with one of them.
    func ownVisible() async -> [FeedItem] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.ownVisibleVisits(asOf: clock)) ?? []
    }

    /// The journal's own photos of visits that are shared: it has them also
    /// where the server has none.
    func journalMoments() async -> [SharedVisit.ID: Moment] {
        guard let line, let journal = journal(for: line), let visits = try? await journal.visits() else { return [:] }
        return Dictionary(
            visits.compactMap { visit in visit.moment.map { (SocialPaths.remoteID(for: visit.id), $0) } }, uniquingKeysWith: { first, _ in first }
        )
    }

    /// Everything friends shared that is on this iPhone, muted friends' visits too.
    func sharedByFriends() async -> [FeedItem]? {
        guard phase == .ready, let line else { return nil }
        return try? await line.store.sharedByFriends()
    }

    /// Friends in the order they shared, and those who haven't yet.
    func roll() async -> FriendRoll? {
        guard phase == .ready, let line, let last = try? await line.store.lastShared() else { return nil }
        return FriendRoll(friends: friends, last: last)
    }

    // MARK: - Notify me

    /// Whether the user hears of this friend's new visits by name. A muted or hidden friend rings for nobody.
    func hasBell(_ id: SocialProfile.ID) -> Bool { !isMuted(id) && !isHidden(id) && notices.hasBell(id, inSample: isSample) }

    /// Kept on this iPhone, like muting. The friend isn't told. The server
    /// hears of it now: with the next read, a notice could still come that isn't wanted.
    func setBell(_ isOn: Bool, _ id: SocialProfile.ID) async {
        if await !SystemQuestion.during({ await notices.setBell(isOn, for: id, inSample: isSample) }) {
            app?.problem = "Notifications are off for Daijin. Turn them on in the Settings app, then try again."
        }
        if !isSample { await pushes.follow() }
    }
}
