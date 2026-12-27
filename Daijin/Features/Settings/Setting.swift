import DaijinCore
import SwiftUI

/// Every setting there is: the page it is on, what it is called, the words it is
/// found by, and how it stands. A new one is a case here and a row on its page,
/// and can then be searched for by itself.
enum Setting: String, CaseIterable, Identifiable, Hashable {
    // On the first page.
    case account, homeTowns, look, appIcon, widget
    case reminders, privacy, money, friends, backup, help
    // Reminders
    case photoReminder, quietShops, pickReminder, weeklyReminder, billReminder, friendNotices, quietHours
    // Privacy
    case audience, spotlight, leaves
    // Money
    case sources, accounts, budget, merchants, shopsWithoutVisits, moneyLock, amounts, moneyPart
    // Friends
    case closeFriends, apart
    // Backup
    case restore, export, storage, erase
    // Help
    case report, openDemo, about
    // The sample's own, first of all while it is open.
    case switchPersonal, clearDemo

    /// Who the user is and how the app looks: rows of their own on the first page.
    static let own: [Setting] = [.account, .homeTowns, .look, .appIcon, .widget]
    /// Each opens a page with everything about it.
    static let doors: [Setting] = [.reminders, .privacy, .money, .friends, .backup, .help]

    var id: Self { self }

    /// The page it is on. `nil` on the first one.
    var door: Setting? {
        switch self {
        case .account, .homeTowns, .look, .appIcon, .widget, .reminders, .privacy, .money, .friends, .backup, .help, .switchPersonal, .clearDemo: nil
        case .photoReminder, .quietShops, .pickReminder, .weeklyReminder, .billReminder, .friendNotices, .quietHours: .reminders
        case .audience, .spotlight, .leaves: .privacy
        case .sources, .accounts, .budget, .merchants, .shopsWithoutVisits, .moneyLock, .amounts, .moneyPart: .money
        case .closeFriends, .apart: .friends
        case .restore, .export, .storage, .erase: .backup
        case .report, .openDemo, .about: .help
        }
    }

    var name: String {
        switch self {
        case .account: "Account"
        case .homeTowns: "Home towns"
        case .look: "Appearance"
        case .appIcon: "App icon"
        case .widget: "Widget"
        case .reminders: "Reminders"
        case .privacy: "Privacy"
        case .money: "Money"
        case .friends: "Friends"
        case .backup: "Backup"
        case .help: "Help"
        case .photoReminder: "Take a photo after I pay"
        case .quietShops: "Shops that never ask"
        case .pickReminder: "A new place every day"
        case .weeklyReminder: "Look at my week"
        case .billReminder: "When a card bill is due"
        case .friendNotices: "News from friends"
        case .quietHours: "Quiet hours"
        case .audience: "Who sees my photos"
        case .spotlight: "Find visits with Siri and Search"
        case .leaves: "What leaves this iPhone"
        case .sources: "Where payments come from"
        case .accounts: "Cards and accounts"
        case .budget: "Budget"
        case .merchants: "Shops"
        case .shopsWithoutVisits: "Shops that are no visit"
        case .moneyLock: "Lock Money"
        case .amounts: "Show amounts on the map and in Journal"
        case .moneyPart: "Show Money"
        case .closeFriends: "Close friends"
        case .apart: "Muted and blocked"
        case .restore: "Restore a backup"
        case .export: "Export"
        case .storage: "Photo storage"
        case .erase: "Erase everything"
        case .report: "Report a problem"
        case .openDemo: "Look around the sample"
        case .about: "About Daijin"
        case .switchPersonal: "Leave the sample"
        case .clearDemo: "Clear sample data"
        }
    }

    /// Other words people look for it by.
    var words: [String] {
        switch self {
        case .account: ["friends profile name handle picture sign in out delete"]
        case .homeTowns: ["city where I live trips travel away vacation"]
        case .look: ["dark light mode system theme colour color black white night"]
        case .appIcon: ["home screen cat sky look"]
        case .widget: ["home screen photo"]
        case .reminders: ["notifications alerts notices"]
        case .privacy: ["private secret data"]
        case .money: ["spending payments bank"]
        case .friends: ["people sharing"]
        case .backup: ["back up save file copy new iPhone password iCloud Drive safe lost"]
        case .help: ["questions how why answers FAQ support"]
        case .photoReminder: ["photo reminder notifications camera payment alert"]
        case .quietShops: ["photo reminder never ask again stop silent"]
        case .pickReminder: ["daily pick notifications cat place alert"]
        case .weeklyReminder: ["weekly reminder notifications money spending alert"]
        case .billReminder: ["bill reminder notifications due credit alert"]
        case .friendNotices: ["from friends notifications requests visits paws plans notes replies alerts"]
        case .quietHours: ["notifications night sleep silent do not disturb"]
        case .audience: ["who sees what visits sharing default public private only me friends café restaurant bar brewery bakery dessert audience"]
        case .spotlight: ["Spotlight index iPhone"]
        case .leaves: ["data server what is sent stays policy how long kept days"]
        case .sources: ["sources Gmail email Apple Pay SMS messages statements import bank notifications connect sync automatic"]
        case .accounts: ["bank cash credit debit"]
        case .budget: ["limit left month spend"]
        case .merchants: ["remembered merchants categories rules learned"]
        case .shopsWithoutVisits: ["not a visit never journal place"]
        case .moneyLock: ["Face ID Touch ID passcode code password secret hide"]
        case .amounts: ["hide prices rupees cost numbers"]
        case .moneyPart: ["hide Money tab put away remove off"]
        case .closeFriends: ["list best private inner circle"]
        case .apart: ["mute unmute block unblock hidden people hide silence"]
        case .restore: ["bring back import file new iPhone move merge replace"]
        case .export: ["CSV spreadsheet JSON Excel copy"]
        case .storage: ["space size cache clear friends photos full"]
        case .erase: ["delete everything reset remove"]
        case .report: ["bug crash hang support contact write broken wrong"]
        case .openDemo: ["demo example try sample data"]
        case .about: ["version acknowledgements licences open source terms policy"]
        case .switchPersonal, .clearDemo: ["demo example real own ledger"]
        }
    }

    /// What UI tests and `-settingsScreen` know it by.
    var identifier: String {
        switch self {
        case .account: "account"
        case .homeTowns: "home-towns"
        case .look: "look"
        case .appIcon: "app-icon"
        case .widget: "widget"
        case .reminders: "reminders"
        case .privacy: "privacy"
        case .money: "money"
        case .friends: "friends"
        case .backup: "backup"
        case .help: "help"
        case .photoReminder: "photo-reminder"
        case .quietShops: "quiet-shops"
        case .pickReminder: "pick-reminder"
        case .weeklyReminder: "weekly-reminder"
        case .billReminder: "bill-reminder"
        case .friendNotices: "friend-notices"
        case .quietHours: "quiet-hours"
        case .audience: "who-sees-what"
        case .spotlight: "spotlight"
        case .leaves: "what-leaves"
        case .sources: "sources"
        case .accounts: "accounts"
        case .budget: "budget"
        case .merchants: "merchants"
        case .shopsWithoutVisits: "shops-without-visits"
        case .moneyLock: "money-lock"
        case .amounts: "show-amounts"
        case .moneyPart: "show-money"
        case .closeFriends: "close-friends"
        case .apart: "muted"
        case .restore: "restore"
        case .export: "export"
        case .storage: "storage"
        case .erase: "erase"
        case .report: "report"
        case .openDemo: "open-demo"
        case .about: "about"
        case .switchPersonal: "switch-personal"
        case .clearDemo: "clear-demo"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        case .homeTowns: "house"
        case .look: "circle.lefthalf.filled"
        case .appIcon: "app"
        case .widget: "square.grid.2x2"
        case .reminders: "bell"
        case .privacy: "hand.raised"
        case .money: "indianrupeesign"
        case .friends: "person.2"
        case .backup: "externaldrive"
        case .help: "questionmark"
        case .photoReminder: "camera"
        case .quietShops: "bell.slash"
        case .pickReminder: "pawprint"
        case .weeklyReminder: "chart.bar"
        case .billReminder: "calendar"
        case .friendNotices: "person.2"
        case .quietHours: "moon"
        case .audience: "eye"
        case .spotlight: "magnifyingglass"
        case .leaves: "iphone"
        case .sources: "arrow.down"
        case .accounts: "creditcard"
        case .budget: "target"
        case .merchants: "bag"
        case .shopsWithoutVisits: "mappin.slash"
        case .moneyLock: "lock"
        case .amounts: "indianrupeesign"
        case .moneyPart: "indianrupeesign.circle"
        case .closeFriends: "heart"
        case .apart: "speaker.slash"
        case .restore: "arrow.counterclockwise"
        case .export: "square.and.arrow.up"
        case .storage: "photo"
        case .erase: "trash"
        case .report: "exclamationmark.bubble"
        case .openDemo: "sparkles"
        case .about: "info"
        case .switchPersonal: "arrow.uturn.backward"
        case .clearDemo: "trash"
        }
    }

    /// What belongs together shares a color.
    var tint: Tint {
        switch self {
        case .account, .homeTowns, .widget, .openDemo: .sea
        case .look, .appIcon, .quietHours, .pickReminder: .iris
        case .reminders, .photoReminder, .billReminder: .rose
        case .privacy, .audience, .spotlight, .leaves, .moneyLock: .sea
        case .money, .sources, .accounts, .budget, .merchants, .amounts, .moneyPart, .weeklyReminder: .leaf
        case .friends, .friendNotices, .closeFriends: .honey
        case .backup, .restore, .export, .storage: .iris
        case .help, .report, .about: .honey
        case .quietShops, .shopsWithoutVisits, .apart, .erase, .switchPersonal, .clearDemo: .stone
        }
    }

    /// Whether it means anything in this build, for this ledger and as things stand.
    func isOffered(in model: AppModel, _ figures: SettingsFigures) -> Bool {
        switch self {
        case .account: model.social.isOffered && (model.social.isSignedIn || model.social.phase == .signedOut)
        case .audience: model.social.isOffered
        case .friends, .closeFriends, .apart: model.social.phase == .ready
        // About the user's own days, never the sample's.
        case .friendNotices: !model.isDemo && model.social.phase == .ready
        case .reminders, .photoReminder, .pickReminder, .quietHours: !model.isDemo
        case .weeklyReminder, .billReminder: !model.isDemo && model.isMoneyShown
        // Only once there is one to take back.
        case .quietShops: !model.isDemo && figures.quietShops > 0
        case .shopsWithoutVisits: model.isMoneyShown && figures.shopsWithoutVisits > 0
        case .accounts, .budget, .merchants, .amounts: model.isMoneyShown
        // The sample's money is made up and always there, and nothing real gets into it.
        case .sources, .moneyLock: !model.isDemo && model.isMoneyShown
        case .moneyPart: !model.isDemo
        // A sample is nothing to keep.
        case .restore, .erase, .openDemo: !model.isDemo
        case .switchPersonal, .clearDemo: model.isDemo
        default: true
        }
    }
}

/// What the rows say that has to be read first.
struct SettingsFigures: Equatable {
    var merchants: Int?
    var photoBytes: Int64?
    var quietShops = 0
    var shopsWithoutVisits = 0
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
        case .look: return preferences.look.name
        case .appIcon: return AppIconPage.Choice.current.name
        case .reminders:
            let count = [
                model.capture.reminderIsOn, model.round.reminder.setting.isOn, model.isMoneyShown && model.nudge.plan.nudge != nil,
                model.isMoneyShown && model.dueReminder.reminder != nil, social.phase == .ready && social.notices.isOn,
            ].count { $0 }
            return reminder(count == 0 ? nil : "\(count) on")
        case .money: return !model.isMoneyShown ? "Hidden" : !model.isDemo && model.moneyLock.isOn ? "Locked" : nil
        case .backup: return model.isDemo ? nil : model.lastBackupAt?.formatted(.dateTime.day().month(.abbreviated)) ?? "Never"
        case .friendNotices:
            let count = preferences.notices.kindsOn.count
            let some = count == 0 ? "Off" : count == NoticeChoices.Kind.allCases.count ? "On" : "\(count) kinds"
            return reminder(social.notices.isOn ? some : nil)
        case .photoReminder: return reminder(model.capture.reminderIsOn ? "On" : nil)
        case .quietShops: return "\(figures.quietShops)"
        case .pickReminder:
            let setting = model.round.reminder.setting
            return reminder(setting.isOn ? time(setting.hour, setting.minute) : nil)
        case .weeklyReminder: return reminder(model.nudge.plan.nudge.map { model.calendar.shortWeekdaySymbols[$0.weekday - 1] + ", " + time($0.hour, $0.minute) })
        case .billReminder: return reminder(model.dueReminder.reminder.map { $0.daysBefore == 1 ? "1 day before" : "\($0.daysBefore) days before" })
        case .quietHours: return preferences.notices.quiet.map { "\(time($0.start / 60, $0.start % 60)) – \(time($0.end / 60, $0.end % 60))" } ?? "Off"
        case .audience: return model.audienceDefaults.shared?.name ?? "Changed"
        case .spotlight: return model.spotlight.isOn ? "On" : "Off"
        case .sources:
            let count = model.messages.count(where: \.isOn) + (model.wallet.isOn ? 1 : 0) + (model.gmail.isConnected ? 1 : 0)
            return count == 0 ? nil : "\(count) on"
        case .accounts: return "\(model.spendingAccounts.count)"
        case .merchants: return figures.merchants.flatMap { $0 == 0 ? nil : "\($0)" }
        case .shopsWithoutVisits: return "\(figures.shopsWithoutVisits)"
        case .moneyLock: return model.moneyLock.isOn ? "On" : "Off"
        case .amounts: return preferences.showsAmounts ? "On" : "Off"
        case .moneyPart: return model.isMoneyShown ? "On" : "Off"
        case .closeFriends: return social.closeFriends.isEmpty ? nil : "\(social.closeFriends.count)"
        case .apart:
            let count = social.muted.count + social.hidden.count + social.blocked.count
            return count == 0 ? nil : "\(count)"
        case .storage: return figures.photoBytes.map { $0.formatted(.byteCount(style: .file, spellsOutZero: false)) }
        case .about: return AppVersion.number
        case .widget, .privacy, .friends, .help, .leaves, .budget, .restore, .export, .erase, .report, .openDemo, .switchPersonal, .clearDemo: return nil
        }
    }
}

extension AppModel {
    /// What isn't in memory already. A row stands without its figure meanwhile.
    func settingsFigures() async -> SettingsFigures {
        var figures = SettingsFigures()
        figures.merchants = try? await store?.merchantRules().count
        figures.shopsWithoutVisits = (try? await store?.shopsWithoutVisits().count) ?? 0
        if !isDemo { figures.quietShops = (try? await personalJournal?.quietShops().count) ?? 0 }
        let photos = await moments.size(), friends = await social.photoSizes()
        figures.photoBytes = photos + friends.friends + friends.copies
        return figures
    }
}
