import DaijinCore
import Foundation
import Network
import Observation
import SwiftUI
import UIKit
@preconcurrency import UserNotifications

/// What the user set about the app itself: how it looks and feels, when it may
/// speak up, who sees a new photo, and what it may fetch away from Wi-Fi.
@Observable
final class Preferences {
    enum Look: String, CaseIterable, Identifiable {
        case system, light, dark

        var id: Self { self }

        var name: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        fileprivate var style: UIUserInterfaceStyle {
            switch self {
            case .system: .unspecified
            case .light: .light
            case .dark: .dark
            }
        }
    }

    var look: Look {
        didSet {
            defaults.set(look.rawValue, forKey: Self.lookKey)
            applyLook()
        }
    }
    var hasHaptics: Bool {
        didSet {
            defaults.set(hasHaptics, forKey: Self.hapticsKey)
            Haptic.isOn = hasHaptics
        }
    }
    /// Away from Wi-Fi friends' photos come small.
    var savesData: Bool { didSet { defaults.set(savesData, forKey: Self.dataKey) } }
    /// Kept through `AppModel.setNotices`, which also moves what iOS was handed.
    fileprivate(set) var notices: NoticeChoices {
        didSet {
            notices.save(to: defaults)
            QuietHours.choices = notices
        }
    }
    /// Kept through `AppModel.setAudience`, which also tells the journal.
    fileprivate(set) var audience: AudienceDefaults { didSet { audience.save(to: defaults) } }

    /// Whether the user wants Money. `AppModel.isMoneyOn` and `isMoneyShown` answer for the ledger on screen.
    var money: MoneyPart { didSet { defaults.set(money.rawValue, forKey: Self.moneyKey) } }
    /// "Show amounts on the map and in Journal". Off until the user says so: those pages are shown to others.
    /// Pages ask `AppModel.showsAmountsOutsideMoney`.
    var showsAmounts: Bool { didSet { defaults.set(showsAmounts, forKey: Self.amountsKey) } }

    /// When the user last put a backup somewhere.
    var lastBackupAt: Date? { didSet { defaults.set(lastBackupAt, forKey: Self.backupKey) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let network = NWPathMonitor()

    private static let lookKey = "look"
    private static let hapticsKey = "haptics"
    private static let dataKey = "savesData"
    private static let backupKey = "lastBackup"
    static let moneyKey = "moneyPart"
    static let amountsKey = "showsAmounts"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        look = defaults.string(forKey: Self.lookKey).flatMap(Look.init) ?? .system
        hasHaptics = defaults.object(forKey: Self.hapticsKey) as? Bool ?? true
        savesData = defaults.bool(forKey: Self.dataKey)
        lastBackupAt = defaults.object(forKey: Self.backupKey) as? Date
        money = defaults.string(forKey: Self.moneyKey).flatMap(MoneyPart.init) ?? .undecided
        showsAmounts = defaults.bool(forKey: Self.amountsKey)
        notices = NoticeChoices.load(from: defaults)
        audience = AudienceDefaults.load(from: defaults)
        Haptic.isOn = hasHaptics
        QuietHours.choices = notices
        network.start(queue: DispatchQueue(label: "Daijin.Network", qos: .utility))
    }

    func setAudience(_ audience: AudienceDefaults) { self.audience = audience }

    /// Whether a friend's photo should come small right now. A personal
    /// hotspot counts as expensive too.
    var prefersSmallPhotos: Bool { savesData && network.currentPath.isExpensive }

    /// On the windows, so that sheets and the system's own menus follow too.
    func applyLook() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != look.style { window.overrideUserInterfaceStyle = look.style }
        }
    }

    /// Everything was erased.
    func forget() {
        look = .system
        hasHaptics = true
        savesData = false
        notices = NoticeChoices()
        audience = AudienceDefaults()
        lastBackupAt = nil
        money = .undecided
        showsAmounts = false
        for key in [Self.lookKey, Self.hapticsKey, Self.dataKey, Self.backupKey, Self.moneyKey, Self.amountsKey] { defaults.removeObject(forKey: key) }
        NoticeChoices.forget(in: defaults)
        AudienceDefaults.forget(in: defaults)
    }
}

/// The hours nothing may be said in, for everything here that notifies. One
/// place, set by `Preferences`.
enum QuietHours {
    fileprivate(set) static var choices = NoticeChoices()

    static var isNow: Bool { choices.isQuiet(at: .now, calendar: .autoupdatingCurrent) }

    /// When to say something meant for `date`, on the same day. `nil`: not at all.
    static func moved(_ date: Date, calendar: Calendar) -> Date? { choices.moved(date, calendar: calendar) }
}

/// Whether iOS lets Daijin notify. Only its own settings change that, at any
/// time, so it is asked again whenever a page that shows it comes to the front.
///
/// What the user chose in Daijin is another thing, and stays as it is
/// meanwhile: the switches show off while nothing can be said, and are back
/// when it can.
@Observable
final class NoticePermission {
    private(set) var isDenied = false

    func check() async {
        let now = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        if now != isDenied { isDenied = now }
    }
}

extension AppModel {
    /// Asks iOS again. Whatever was switched on while it said no starts now.
    func checkNoticePermission() async {
        await permission.check()
        guard !permission.isDenied else { return }
        await round.reminder.recheck()
        await social.notices.recheck()
        await social.pushes.follow()
        await capture.recheckReminder()
        // One that was never on waits for its own page, which knows the day and time.
        if nudge.plan.nudge != nil, preferences.money != .hidden { await nudge.recheck(wanting: nil, calendar: calendar) }
        if dueReminder.reminder != nil { await dueReminder.recheck(wanting: nil, calendar: calendar) }
    }

    /// Other notices or other quiet hours. Reminders that wait at iOS move along.
    func setNotices(_ choices: NoticeChoices) async {
        let hasMoved = choices.quiet != preferences.notices.quiet
        preferences.notices = choices
        await social.pushes.follow()
        guard hasMoved else { return }
        await extendNudge()
        await round.reminder.scheduleAgain()
        await social.keeper.scheduleAgain(calendar: calendar)
        if !isDemo { await dueReminder.follow(preferences.money == .hidden ? [] : cards, calendar: calendar) }
    }

    /// Who sees a new photo. The sample's answers go no further than the sample.
    var audienceDefaults: AudienceDefaults { isDemo ? sampleAudience : preferences.audience }

    func setAudience(_ audience: Visit.Audience, at category: PlaceCategory) {
        var changed = audienceDefaults
        changed.set(audience, at: category)
        setAudience(changed)
    }

    func setAudience(_ audience: AudienceDefaults) {
        if isDemo { sampleAudience = audience } else { preferences.audience = audience }
        journal?.audienceDefaults = audience
    }
}

extension View {
    /// For a page with a switch about notifications.
    func followsNoticePermission() -> some View { modifier(FollowsNoticePermission()) }
}

private struct FollowsNoticePermission: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { await model.checkNoticePermission() }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await model.checkNoticePermission() }
            }
    }
}

/// A switch about notifications: off for as long as iOS lets nothing through,
/// whatever was chosen, with the way to iOS's settings on the page.
struct NoticeToggle: View {
    var name: String
    var isOn: Bool
    var set: (Bool) async -> Void
    @Environment(AppModel.self) private var model

    init(_ name: String, isOn: Bool, set: @escaping (Bool) async -> Void) {
        self.name = name
        self.isOn = isOn
        self.set = set
    }

    var body: some View {
        Toggle(name, isOn: Binding { isOn && !model.permission.isDenied } set: { isOn in
            Task {
                // Switching one on is when iOS may ask.
                await SystemQuestion.during { await set(isOn) }
                await model.permission.check()
            }
        })
        .tint(Color.secondaryInk)
    }
}
