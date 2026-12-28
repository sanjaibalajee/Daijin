import DaijinCore
import SwiftUI

/// Settings as a sheet of its own, from Money.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path: NavigationPath

    /// - Parameter page: Opens there, with the rest of Settings one step back.
    init(opensOn page: Setting? = nil) {
        let path = NavigationPath(page.map { [$0] } ?? [])
        #if DEBUG
        _path = State(initialValue: SettingsDebug.screen == nil ? path : SettingsDebug.path)
        #else
        _path = State(initialValue: path)
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsPage { dismiss() }
                .ledgerDestinations()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentsProblems()
    }
}

/// Who the user is and how the app looks, and under that a few pages with
/// everything else. A search finds each setting by any of its words. The profile
/// pushes it, Money shows it as a sheet.
struct SettingsPage: View {
    /// Closes the sheet the page is in, before a change of ledger or a jump to another tab.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var typed = ""
    @State private var figures = SettingsFigures()
    @State private var isClearingDemo = false
    @State private var addedInDemo = 0

    var body: some View {
        Page(rowsSetHeight: true) {
            if isSearching {
                ForEach(found) { row($0).frame(minHeight: Row.height) }
            } else {
                if model.isDemo {
                    row(.switchPersonal).frame(minHeight: Row.height)
                    clearing.frame(minHeight: Row.height)
                    Gap()
                }
                ForEach(offered(Setting.own)) { row($0).frame(minHeight: Row.height) }
                Gap()
                ForEach(offered(Setting.doors)) { row($0).frame(minHeight: Row.height) }
                CatMotion(.chaseTail)
                    .frame(width: 104)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.extraLarge)
            }
        }
        .overlay {
            if isSearching, found.isEmpty { CatNote("Nothing with that name", .magnifier, width: 120).accessibilityIdentifier("settings-none") }
        }
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search settings")
        .autocorrectionDisabled()
        .navigationDestination(for: Setting.self) { page($0) }
        .navigationTitle(model.isDemo ? "Sample settings" : "Settings")
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
        .task(id: model.revision) { await load() }
        #if DEBUG
        .onAppear { if typed.isEmpty { typed = SettingsDebug.query } }
        #endif
    }

    private var isSearching: Bool { !typed.trimmingCharacters(in: .whitespaces).isEmpty }

    private func offered(_ settings: [Setting]) -> [Setting] { settings.filter { $0.isOffered(in: model, figures) } }

    private var found: [Setting] {
        WordSearch.matches(typed, in: offered(Setting.allCases), name: \.name) { $0.words + ($0.door.map { [$0.name] } ?? []) }
    }

    // MARK: - Rows

    private func looks(_ setting: Setting) -> some View {
        Picker(selection: Bindable(model.preferences).look) {
            ForEach(Preferences.Look.allCases) { Text($0.name).tag($0) }
        } label: {
            SettingName(setting)
        }
    }

    @ViewBuilder
    private func row(_ setting: Setting) -> some View {
        switch setting {
        case .look:
            if typeSize.isAccessibilitySize {
                // Stacked by the system, the choice would stand under the icon.
                Menu { looks(setting).pickerStyle(.inline) } label: { SettingLabel(setting: setting, state: model.preferences.look.name) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(setting.identifier)
            } else {
                looks(setting).tint(Color.secondaryInk).accessibilityIdentifier(setting.identifier)
            }
        case .account:
            button(setting) {
                dismiss()
                model.social.wantsAccount = model.social.isSignedIn
                model.tab = .friends
            }
        case .openDemo: button(setting) { leave { await model.startWithDemo() } }
        case .switchPersonal: button(setting) { leave { await model.startPersonal() } }
        case .clearDemo: clearing
        default: SettingLink(setting, figures)
        }
    }

    private func button(_ setting: Setting, action: @escaping () -> Void) -> some View {
        Button(action: action) { SettingLabel(setting: setting, state: setting.state(in: model, figures)) }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(setting.identifier)
    }

    private var clearing: some View {
        Button(role: .destructive) {
            Task {
                guard let count = await model.entriesAddedInDemo() else { return }
                addedInDemo = count
                isClearingDemo = true
            }
        } label: {
            SettingName(.clearDemo).foregroundStyle(.red)
        }
        .accessibilityIdentifier(Setting.clearDemo.identifier)
        .confirmationDialog("Clear sample data?", isPresented: $isClearingDemo, titleVisibility: .visible) {
            if addedInDemo > 0 {
                Button("Clear, but keep what I added") { leave { await model.clearDemo(keepingMyEntries: true) } }
            }
            Button(addedInDemo > 0 ? "Clear everything here" : "Clear sample data", role: .destructive) {
                leave { await model.clearDemo(keepingMyEntries: false) }
            }
        } message: {
            Text(clearMessage)
        }
    }

    private var clearMessage: String {
        let loss = "Cards, shops and limits set here go too. Your own payments and visits stay."
        return switch addedInDemo {
        case 0: loss
        case 1: "You added 1 payment here. \(loss)"
        default: "You added \(addedInDemo) payments here. \(loss)"
        }
    }

    private func leave(_ change: @escaping () async -> Void) {
        dismiss()
        Task { await change() }
    }

    // MARK: - Pages

    /// A setting that is a switch is on the page behind its door.
    @ViewBuilder
    private func page(_ setting: Setting) -> some View {
        switch setting {
        case .homeTowns: HomeTownsView()
        case .appIcon: AppIconPage()
        case .widget: WidgetPage()
        case .friendNotices: FriendNoticesView()
        case .quietShops: QuietShopsView()
        case .audience: AudienceView()
        case .leaves: LeavesView(dismiss: dismiss)
        case .sources:
            SourcesView {
                dismiss()
                model.openReview()
            }
        case .accounts: AccountsView().lockedByMoney()
        case .merchants: MerchantMemoryView().lockedByMoney()
        case .shopsWithoutVisits: ShopsWithoutVisitsView().lockedByMoney()
        case .closeFriends: CloseFriendsView()
        case .apart: ApartView()
        case .export: ExportView()
        case .storage: StorageView()
        case .report: ReportProblemView()
        case .about: AboutView()
        case .reminders, .photoReminder, .pickReminder, .weeklyReminder, .billReminder, .quietHours: RemindersView().toolbar { done }
        case .privacy, .spotlight: PrivacyView().toolbar { done }
        case .money, .budget, .moneyLock, .amounts, .moneyPart: MoneySettingsView(dismiss: dismiss).toolbar { done }
        case .friends: FriendsSettingsView().toolbar { done }
        case .backup, .restore, .erase: BackupView().toolbar { done }
        case .help: HelpView { leave { await model.startWithDemo() } }.toolbar { done }
        // Changed on the row itself.
        case .account, .look, .openDemo, .switchPersonal, .clearDemo: EmptyView()
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done", action: dismiss) }
    }

    private func load() async {
        await model.loadAtlas()
        figures = await model.settingsFigures()
        if model.social.phase == .ready { await model.social.refreshBlocked() }
        guard !model.isDemo else { return }
        await model.gmail.load()
        await model.wallet.load()
        for messages in model.messages { await messages.load() }
    }
}

/// The few settings about friends that aren't on the friend's own page.
private struct FriendsSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            ForEach([Setting.closeFriends, .audience, .friendNotices, .apart].filter { $0.isOffered(in: model, SettingsFigures()) }) { SettingLink($0) }
        }
        .navigationTitle(Setting.friends.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Parts of a row

/// A setting's icon and name.
struct SettingName: View {
    var setting: Setting
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ setting: Setting) { self.setting = setting }

    var body: some View {
        HStack(spacing: Space.medium) {
            IconSlot(setting.symbol, tint: setting.tint)
            Text(setting.name).multilineTextAlignment(.leading)
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : Space.half)
    }
}

/// The same, and how it stands at the right. Under it at the largest sizes.
struct SettingLabel: View {
    var setting: Setting
    var state: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: 0))
        HStack(alignment: isLarge ? .firstTextBaseline : .center, spacing: Space.medium) {
            IconSlot(setting.symbol, tint: setting.tint)
            layout {
                Text(setting.name)
                if !isLarge { Spacer(minLength: Space.medium) }
                if let state {
                    Text(state)
                        .foregroundStyle(Color.secondaryInk)
                        .monospacedDigit()
                        .multilineTextAlignment(isLarge ? .leading : .trailing)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, isLarge ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }
}

/// A row that opens a setting's page.
struct SettingLink: View {
    var setting: Setting
    var figures: SettingsFigures
    @Environment(AppModel.self) private var model

    init(_ setting: Setting, _ figures: SettingsFigures = SettingsFigures()) {
        self.setting = setting
        self.figures = figures
    }

    var body: some View {
        NavigationLink(value: setting) { SettingLabel(setting: setting, state: setting.state(in: model, figures)) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(setting.identifier)
    }
}

/// A switch with a setting's icon and name.
struct SettingSwitch: View {
    var setting: Setting
    @Binding var isOn: Bool

    init(_ setting: Setting, isOn: Binding<Bool>) {
        self.setting = setting
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) { SettingName(setting) }.tint(Tint.leaf.color)
    }
}

#if DEBUG
/// `-startTab money -settingsScreen` with a setting's identifier (`widget`,
/// `reminders`, `privacy`, `money`, `friends`, `backup`, `help`, `sources`,
/// `who-sees-what`, …), `icon`, or `all` for the list: that page of Settings,
/// without tapping there. `-settingsQuery text` types into the search.
/// `-restoreScreen contents|password|working|done|failed` opens that step of
/// bringing a backup back; `contents` makes a real one of this journal first.
enum SettingsDebug {
    /// Opens Settings once, with the first Money of a launch.
    static var isSpent = false
    static var screen: String? { UserDefaults.standard.string(forKey: "settingsScreen") }
    static var query: String { UserDefaults.standard.string(forKey: "settingsQuery") ?? "" }

    static var path: NavigationPath {
        let name = screen == "icon" ? Setting.appIcon.identifier : screen
        return NavigationPath(Setting.allCases.filter { $0.identifier == name })
    }
}
#endif
