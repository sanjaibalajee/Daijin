import BackgroundTasks
import DaijinCore
import Observation
import UIKit
@preconcurrency import UserNotifications

/// Says on the lock screen what friends did while Daijin was closed: who asks,
/// who left a paw or wants to go, who was somewhere new, and what they did
/// with plans, notes and replies. Off until the
/// user turns it on.
///
/// Where the server sends them through Apple (`PushDesk`), this says nothing
/// itself, or each would come twice. Everywhere else iOS lets the app look now
/// and then, and it looks. No notice ever has an amount, because nothing about
/// friends has one.
@Observable
final class FriendNotices: ReminderDelivery {
    static let task = "com.sanjaibalajee.daijin.friends"
    private nonisolated static let prefix = "friends-"
    private nonisolated static let aboutKey = "about"
    private static let onKey = "social.notices"
    private static let toldKey = "social.told"

    private(set) var isOn: Bool
    /// iOS doesn't let Daijin notify, although the user wants it to.
    private(set) var isBlocked = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.onKey)
    }

    func set(_ wanted: Bool) async {
        if wanted {
            isBlocked = await !requestPermission()
            guard !isBlocked else { return }
        }
        isOn = wanted
        defaults.set(wanted, forKey: Self.onKey)
        if !wanted { forgetScheduled() }
    }

    /// Signed out: the next person decides for themselves.
    func forget() {
        isOn = false
        for key in [Self.onKey, Self.toldKey] { defaults.removeObject(forKey: key) }
        forgetScheduled()
        clearDelivered()
    }

    private func forgetScheduled() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.task)
    }

    /// Asks iOS for a moment later on. It decides when, and whether.
    func schedule() {
        guard isOn else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.task)
        request.earliestBeginDate = .now + 45 * 60
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Looks at what is new. With the app in front it is only noted as known;
    /// behind, it is said once.
    ///
    /// - Parameters:
    ///   - choices: Kinds the user turned off are never said. What comes in
    ///     their quiet hours is said by the first look after them.
    ///   - isPushed: The server says it all, so here it only counts as said.
    func follow(requests: [FriendRequest], activity: [SocialActivity], visits: [FeedItem], choices: NoticeChoices, isPushed: Bool) async {
        var news: [(id: String, words: String)] = requests.map { ("ask.\($0.id.rawValue)", "\($0.profile.firstName) wants to be friends") }
        news += activity.filter(\.isNew).map { ($0.id, $0.sentence) }
        news += visits.map { ("visit.\($0.id.rawValue)", "\($0.author.firstName) was somewhere to eat") }
        let isBehind = UIApplication.shared.applicationState == .background
        if isOn, !isPushed, isBehind, choices.isQuiet(at: .now) { return }
        let told = Set(defaults.stringArray(forKey: Self.toldKey) ?? [])
        // Only what still counts as new is remembered, so the list stays short.
        defaults.set(news.map(\.id), forKey: Self.toldKey)
        let untold = news.filter { !told.contains($0.id) && NoticeKind(activityID: $0.id).map(choices.wants) != false }
        guard isOn, !isPushed, !untold.isEmpty, isBehind else { return }
        let content = UNMutableNotificationContent()
        content.title = "Daijin"
        // One notice for all of it, however much there was.
        content.body = untold.count == 1 ? untold[0].words : "\(untold.count) new things from friends"
        content.sound = .default
        // Tapped, it opens what it names: an identifier, never words.
        let about = untold.count == 1 ? untold[0].id
            : untold.allSatisfy { $0.id.hasPrefix("ask.") } ? Self.requests
            : untold.allSatisfy { new in activity.contains { $0.id == new.id } } ? Self.all : nil
        if let about { content.userInfo = [Self.aboutKey: about] }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.prefix + "news", content: content, trigger: nil))
    }

    func clearDelivered() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.prefix + "news"])
        // Those that came through Apple carry names of Apple's own.
        Task {
            let pushed = await center.deliveredNotifications().map(\.request).filter { Self.isPushed($0.content.userInfo) }.map(\.identifier)
            if !pushed.isEmpty { center.removeDeliveredNotifications(withIdentifiers: pushed) }
        }
    }

    /// Sent by the server's function `push`.
    nonisolated static func isPushed(_ userInfo: [AnyHashable: Any]) -> Bool { userInfo["daijin"] as? String == "friends" }

    /// Several of one kind open the list they are in. No single thing is noted under these.
    private static let requests = "ask.", all = "activity"

    /// What a tapped notice was about. `nil` for a mix, which opens the feed.
    nonisolated static func subject(in userInfo: [AnyHashable: Any]) -> String? { userInfo[aboutKey] as? String }

    nonisolated static func isFriends(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}

extension SocialActivity {
    /// "Asha wants to go to Kaapi Kadai", with the place where it is known.
    func sentence(at place: String?) -> String {
        switch kind {
        case .paw: "\(profile.firstName) left a paw" + (place.map { " at \($0)" } ?? "")
        case .want: place.map { "\(profile.firstName) wants to go to \($0)" } ?? "\(profile.firstName) wants to go where you went"
        case .friend: "You and \(profile.firstName) are friends"
        // Never where: whoever reads over a shoulder isn't in the plan.
        case .planAsked: "\(profile.firstName) asked you to a plan"
        case .planSettled: "\(profile.firstName) settled the plan"
        case .planCancelled: "\(profile.firstName) called off the plan"
        case .planAnswered(.in): "\(profile.firstName) is in"
        case .planAnswered(.out): "\(profile.firstName) can’t make it"
        // Never what it says.
        case .noteLeft: "\(profile.firstName) left you a note"
        case .noteThanked: "\(profile.firstName) read your note"
        case .reply: "\(profile.firstName) replied"
        }
    }

    var sentence: String { sentence(at: nil) }
}
