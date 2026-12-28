import BackgroundTasks
import DaijinCore
import Observation
import UIKit
@preconcurrency import UserNotifications

/// Says on the lock screen what friends did while Daijin was closed: who asks,
/// who left a paw or wants to go, who was somewhere new, and what they did
/// with plans, notes and replies. Off until the user turns it on, and then
/// each kind can be left out by itself.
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
    private static let bellsKey = "social.bells"
    private static let waitingKey = "social.hasWaiting"

    private(set) var isOn: Bool
    /// iOS doesn't let Daijin notify, although the user wants it to.
    private(set) var isBlocked = false
    /// Friends with "Notify me" on. A new visit of theirs is said by their name, also while everything else is off.
    private(set) var bells: Set<SocialProfile.ID>
    /// The sample's, kept only while the app runs.
    private var sampleBells: Set<SocialProfile.ID> = []
    /// Everything from friends was asked for while iOS said no. One friend's bell doesn't count.
    @ObservationIgnored private var waitsForPermission = false
    @ObservationIgnored private let defaults: UserDefaults
    /// Mail is read in the same background moment, of which iOS keeps one
    /// request. Called when friends no longer need it.
    @ObservationIgnored var askForMail: () -> Void = {}

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.onKey)
        bells = Set((defaults.stringArray(forKey: Self.bellsKey) ?? []).map { SocialProfile.ID($0) })
    }

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        let on = defaults.bool(forKey: Self.onKey), kept = Set((defaults.stringArray(forKey: Self.bellsKey) ?? []).map { SocialProfile.ID($0) })
        if on != isOn { isOn = on }
        if kept != bells { bells = kept }
    }

    /// There is something to look for in the background.
    var isListening: Bool { isOn || !bells.isEmpty }

    /// Something of the user's still has to be sent. Kept, for a start in the background.
    var hasWaiting: Bool {
        get { defaults.bool(forKey: Self.waitingKey) }
        set { if newValue != hasWaiting { defaults.set(newValue, forKey: Self.waitingKey) } }
    }

    func set(_ wanted: Bool) async {
        if wanted {
            isBlocked = await !requestPermission()
            waitsForPermission = isBlocked
            guard !isBlocked else { return }
        }
        isBlocked = false
        waitsForPermission = false
        isOn = wanted
        defaults.set(wanted, forKey: Self.onKey)
        if !isListening { forgetScheduled() }
    }

    // MARK: - One friend

    func hasBell(_ id: SocialProfile.ID, inSample: Bool) -> Bool { (inSample ? sampleBells : bells).contains(id) }

    /// Returns `false` when iOS doesn't let Daijin notify. The sample's friends
    /// do nothing while it is closed, so nothing is asked of iOS for them.
    func setBell(_ isOn: Bool, for id: SocialProfile.ID, inSample: Bool) async -> Bool {
        if inSample {
            if isOn { sampleBells.insert(id) } else { sampleBells.remove(id) }
            return true
        }
        if isOn {
            isBlocked = await !requestPermission()
            guard !isBlocked else { return false }
        }
        keep(isOn ? bells.union([id]) : bells.subtracting([id]))
        return true
    }

    /// Whoever is no friend any more has no bell either: a new friendship starts fresh.
    func keepBells(of friends: [SocialProfile]) {
        let left = bells.intersection(friends.map(\.id))
        if left != bells { keep(left) }
    }

    private func keep(_ next: Set<SocialProfile.ID>) {
        bells = next
        defaults.set(next.map(\.rawValue).sorted(), forKey: Self.bellsKey)
        if !isListening { forgetScheduled() }
    }

    /// iOS may have been told otherwise since. What the user asked for then
    /// happens now.
    func recheck() async {
        guard isBlocked, await !isDenied() else { return }
        isBlocked = false
        guard waitsForPermission else { return }
        waitsForPermission = false
        isOn = true
        defaults.set(true, forKey: Self.onKey)
    }

    /// Signed out: the next person decides for themselves.
    func forget() {
        isOn = false
        waitsForPermission = false
        bells = []
        for key in [Self.onKey, Self.toldKey, Self.bellsKey, Self.waitingKey] { defaults.removeObject(forKey: key) }
        forgetScheduled()
        clearDelivered()
    }

    private func forgetScheduled() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.task)
        // What the user shared may still have to go, and mail to be read.
        schedule()
        askForMail()
    }

    /// Asks iOS for a moment later on. It decides when, and whether.
    func schedule() {
        guard isListening || hasWaiting else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.task)
        request.earliestBeginDate = .now + 45 * 60
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Looks at what is new. With the app in front it is only noted as known;
    /// behind, it is said once.
    ///
    /// - Parameter isPushed: The server says it all, so here it only counts as said.
    func follow(requests: [FriendRequest], activity: [SocialActivity], visits: [FeedItem], isPushed: Bool) async {
        let isBehind = UIApplication.shared.applicationState == .background
        // Not noted as known either, so the first look after the quiet hours says it.
        if isListening, !isPushed, isBehind, QuietHours.isNow { return }
        var news: [(kind: NoticeChoices.Kind, item: FriendNews.Item)] = requests.map {
            (.requests, .init(id: "ask.\($0.id.rawValue)", words: "\($0.profile.firstName) wants to be friends"))
        }
        news += activity.filter(\.isTold).map { ($0.kind.notice, .init(id: $0.id, words: $0.sentence)) }
        news += visits.map { visit in
            let name = visit.author.firstName
            let bell = bells.contains(visit.author.id) ? name : nil
            return (.visits, .init(id: "visit.\(visit.id.rawValue)", words: "\(name) was somewhere to eat", bell: bell))
        }
        let told = Set(defaults.stringArray(forKey: Self.toldKey) ?? [])
        // Only what still counts as new is remembered, so the list stays short.
        defaults.set(news.map(\.item.id), forKey: Self.toldKey)
        // A friend's bell rings also when visits in general are off.
        let wanted = news.filter { QuietHours.choices[$0.kind] || $0.item.bell != nil }.map(\.item)
        let fresh = FriendNews(wanted, told: told, all: isOn), untold = fresh.items
        guard !isPushed, let line = fresh.line, isBehind else { return }
        let content = UNMutableNotificationContent()
        content.title = "Daijin"
        // One notice for all of it, however much there was.
        content.body = line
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
        case .went: "\(profile.firstName) went" + (place.map { " to \($0)" } ?? "") + " because of you"
        case .friend: "You and \(profile.firstName) are friends"
        // Never where: whoever reads over a shoulder isn't in the plan.
        case .planAsked: "\(profile.firstName) asked you to a plan"
        case .planSettled: "\(profile.firstName) settled the plan"
        case .planCancelled: "\(profile.firstName) called off the plan"
        case .planAnswered(.in): "\(profile.firstName) is in"
        case .planAnswered(.out): "\(profile.firstName) can’t make it"
        // Never what it says.
        case .planLine: "\(profile.firstName) wrote in the plan"
        case .noteLeft: "\(profile.firstName) left you a note"
        case .noteThanked: "\(profile.firstName) read your note"
        case .reply: "\(profile.firstName) replied"
        }
    }

    var sentence: String { sentence(at: nil) }
}
