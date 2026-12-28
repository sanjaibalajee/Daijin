import DaijinCore
import SwiftUI

/// Every setting there is: where it belongs, what it is called, the words it is
/// found by, and how it stands. A new one is a case here and a page in
/// `SettingsPage`, and can then be searched for by itself.
enum Setting: String, CaseIterable, Identifiable, Hashable {
    case account, homeTowns
    case audience, closeFriends, muted, blocked
    case friendNotices, photoReminder, pickReminder, weeklyReminder, billReminder, quietHours
    case look, appIcon, haptics, widget
    case accounts, sources, merchants
    case storage, spotlight
    case backup, restore, export, privacy, openDemo, switchPersonal, clearDemo
    case help, report
    case about

    enum Group: String, CaseIterable, Identifiable {
        case sample = "Sample data", you = "You", friends = "Friends and sharing", notifications = "Notifications", look = "Look"
        case money = "Money", journal = "Journal", data = "Your data", help = "Help", about = "About"

        var id: Self { self }
        var settings: [Setting] { Setting.allCases.filter { $0.group == self } }
    }

    var id: Self { self }

    var group: Group {
        switch self {
        case .switchPersonal, .clearDemo: .sample
        case .account, .homeTowns: .you
        case .audience, .closeFriends, .muted, .blocked: .friends
        case .friendNotices, .photoReminder, .pickReminder, .weeklyReminder, .billReminder, .quietHours: .notifications
        case .look, .appIcon, .haptics, .widget: .look
        case .accounts, .sources, .merchants: .money
        case .storage, .spotlight: .journal
        case .backup, .restore, .export, .privacy, .openDemo: .data
        case .help, .report: .help
        case .about: .about
        }
    }

    var name: String {
        switch self {
        case .account: "Account"
        case .homeTowns: "Home towns"
        case .audience: "Who sees what"
        case .closeFriends: "Close friends"
        case .muted: "Muted"
        case .blocked: "Blocked"
        case .friendNotices: "From friends"
        case .photoReminder: "Photo reminder"
        case .pickReminder: "Daily pick"
        case .weeklyReminder: "Weekly reminder"
        case .billReminder: "Bill reminder"
        case .quietHours: "Quiet hours"
        case .look: "Appearance"
        case .appIcon: "App icon"
        case .haptics: "Haptics"
        case .widget: "Widget"
        case .accounts: "Accounts"
        case .sources: "Sources"
        case .merchants: "Remembered merchants"
        case .storage: "Photo storage"
        case .spotlight: "Spotlight and Siri"
        case .backup: "Back up"
        case .restore: "Bring back a backup"
        case .export: "Export and erase"
        case .privacy: "Privacy"
        case .openDemo: "Try with sample data"
        case .switchPersonal: "Switch to my own ledger"
        case .clearDemo: "Clear sample data"
        case .help: "Questions"
        case .report: "Report a problem"
        case .about: "About Daijin"
        }
    }

    /// Other words people look for it by.
    var words: [String] {
        switch self {
        case .homeTowns: ["city where I live trips travel away vacation"]
        case .account: ["friends profile name handle picture sign in out delete"]
        case .audience: ["sharing default public private only me friends café restaurant bar brewery bakery dessert photos audience"]
        case .closeFriends: ["list best private inner circle"]
        case .muted: ["mute friends hide silence unmute"]
        case .blocked: ["block people unblock"]
        case .friendNotices: ["notifications requests visits paws plans notes replies alerts"]
        case .photoReminder: ["notifications take camera after payment alert"]
        case .pickReminder: ["notifications cat place every day alert"]
        case .weeklyReminder: ["notifications week money spending alert"]
        case .billReminder: ["notifications card due credit alert"]
        case .quietHours: ["notifications night sleep silent do not disturb"]
        case .look: ["dark light mode system theme colour color"]
        case .appIcon: ["home screen cat sky"]
        case .haptics: ["vibration vibrate touch feel"]
        case .widget: ["home screen photo"]
        case .accounts: ["cards bank cash credit debit"]
        case .sources: ["Gmail email Apple Pay SMS messages statements import bank notifications connect sync"]
        case .merchants: ["shops categories rules learned"]
        case .storage: ["space size cache clear friends photos Wi-Fi mobile data full"]
        case .spotlight: ["search iPhone index"]
        case .backup: ["save file copy new iPhone password iCloud Drive"]
        case .restore: ["import restore file new iPhone move merge replace"]
        case .export: ["CSV spreadsheet JSON delete everything reset"]
        case .privacy: ["data server what is sent stays policy"]
        case .openDemo, .switchPersonal, .clearDemo: ["demo example real own"]
        case .help: ["help how why answers FAQ support"]
        case .report: ["bug crash hang support contact write broken"]
        case .about: ["version acknowledgements licences open source terms policy"]
        }
    }

    /// What UI tests and `-settingsScreen` know it by.
    var identifier: String {
        switch self {
        case .account: "account"
        case .homeTowns: "home-towns"
        case .audience: "who-sees-what"
        case .closeFriends: "close-friends"
        case .muted: "muted"
        case .blocked: "blocked"
        case .friendNotices: "friend-notices"
        case .photoReminder: "photo-reminder"
        case .pickReminder: "pick-reminder"
        case .weeklyReminder: "weekly-reminder"
        case .billReminder: "bill-reminder"
        case .quietHours: "quiet-hours"
        case .look: "look"
        case .appIcon: "app-icon"
        case .haptics: "haptics"
        case .widget: "widget"
        case .accounts: "accounts"
        case .sources: "sources"
        case .merchants: "merchants"
        case .storage: "storage"
        case .spotlight: "spotlight"
        case .backup: "backup"
        case .restore: "restore"
        case .export: "export-erase"
        case .privacy: "privacy"
        case .openDemo: "open-demo"
        case .switchPersonal: "switch-personal"
        case .clearDemo: "clear-demo"
        case .help: "help"
        case .report: "report"
        case .about: "about"
        }
    }

    /// Whether it means anything in this build and for this ledger.
    func isOffered(in model: AppModel) -> Bool {
        switch self {
        case .account: model.social.isOffered && (model.social.isSignedIn || model.social.phase == .signedOut)
        case .audience: model.social.isOffered
        case .closeFriends, .muted, .blocked: model.social.phase == .ready
        // About the user's own days, never the sample's.
        case .friendNotices: !model.isDemo && model.social.phase == .ready
        case .photoReminder, .pickReminder, .weeklyReminder, .billReminder, .quietHours: !model.isDemo
        // A sample is nothing to keep, and nothing real may get into it.
        case .backup, .restore, .openDemo: !model.isDemo
        case .switchPersonal, .clearDemo: model.isDemo
        default: true
        }
    }
}

/// What the rows say that has to be read first.
struct SettingsFigures: Equatable {
    var merchants: Int?
    var photoBytes: Int64?
}

extension Setting {
    /// How it stands: "Dark", "Off", "3". `nil` where there is nothing to say.
    func state(in model: AppModel, _ figures: SettingsFigures) -> String? {
        let social = model.social, preferences = model.preferences, isDenied = model.permission.isDenied
        func time(_ hour: Int, _ minute: Int) -> String {
            (model.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now).formatted(date: .omitted, time: .shortened)
        }
        func reminder(_ words: String?) -> String { isDenied ? "Off" : words ?? "Off" }
        switch self {
        case .account: return social.isSignedIn ? (social.handle.isEmpty ? "Not finished" : "@\(social.handle)") : "Signed out"
        // Chosen by the user. Otherwise Daijin works it out from the visits.
        case .homeTowns: return model.isDemo || model.homeTowns.isEmpty ? nil : model.homeTowns.compactMap { model.atlas.town($0)?.name }.formatted(.list(type: .and))
        case .audience: return model.audienceDefaults.isEmpty ? "Usual" : "Changed"
        case .closeFriends: return social.closeFriends.isEmpty ? "None" : "\(social.closeFriends.count)"
        case .muted: return social.muted.isEmpty ? "None" : "\(social.muted.count)"
        case .blocked: return social.blocked.isEmpty ? "None" : "\(social.blocked.count)"
        case .friendNotices:
            let count = preferences.notices.kindsOn.count
            let some = count == 0 ? "Off" : count == NoticeChoices.Kind.allCases.count ? "On" : "\(count) kinds"
            return reminder(social.notices.isOn ? some : nil)
        case .photoReminder: return reminder(model.capture.reminderIsOn ? "On" : nil)
        case .pickReminder:
            let setting = model.round.reminder.setting
            return reminder(setting.isOn ? time(setting.hour, setting.minute) : nil)
        case .weeklyReminder: return reminder(model.nudge.plan.nudge.map { model.calendar.shortWeekdaySymbols[$0.weekday - 1] + ", " + time($0.hour, $0.minute) })
        case .billReminder: return reminder(model.dueReminder.reminder.map { $0.daysBefore == 1 ? "1 day before" : "\($0.daysBefore) days before" })
        case .quietHours: return preferences.notices.quiet.map { "\(time($0.start / 60, $0.start % 60)) – \(time($0.end / 60, $0.end % 60))" } ?? "Off"
        case .look: return preferences.look.name
        case .appIcon: return AppIconPage.Choice.current.name
        case .haptics: return preferences.hasHaptics ? "On" : "Off"
        case .accounts: return "\(model.spendingAccounts.count)"
        case .sources:
            guard !model.isDemo else { return nil }
            let count = model.messages.count(where: \.isOn) + (model.wallet.isOn ? 1 : 0) + (model.gmail.isConnected ? 1 : 0)
            return count == 0 ? "Off" : "\(count) on"
        case .merchants: return figures.merchants.map { $0 == 0 ? "None" : "\($0)" }
        case .storage: return figures.photoBytes.map { $0.formatted(.byteCount(style: .file)) }
        case .spotlight: return model.spotlight.isOn ? "On" : "Off"
        case .backup: return model.lastBackupAt?.formatted(.dateTime.day().month(.abbreviated)) ?? "Never"
        case .about: return AppVersion.number
        case .widget, .restore, .export, .privacy, .openDemo, .switchPersonal, .clearDemo, .help, .report: return nil
        }
    }
}
