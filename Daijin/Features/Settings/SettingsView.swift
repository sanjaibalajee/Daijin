import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings as a sheet of its own, from Money.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    @State private var path = SettingsDebug.path
    #else
    @State private var path = NavigationPath()
    #endif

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

/// Everything there is to set, in groups, each with how it stands. A search
/// finds one by any of its words. The profile pushes it, Money shows it as a sheet.
struct SettingsPage: View {
    /// Closes the sheet the page is in, before a change of ledger or a jump to another tab.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @State private var figures = SettingsFigures()
    @State private var isClearingDemo = false
    @State private var addedInDemo = 0
    @State private var isPickingBackup = false

    var body: some View {
        Page {
            if isSearching {
                ForEach(found) { row($0) }
            } else {
                ForEach(Setting.Group.allCases) { group($0) }
                CatMotion(.tail)
                    .frame(width: 104)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.extraLarge)
            }
        }
        .overlay {
            if isSearching, found.isEmpty { CatNote("Nothing with that name", .confused, width: 120).accessibilityIdentifier("settings-none") }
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
        // It opens on the root, over whatever is there: the first launch and Files do the same.
        .fileImporter(isPresented: $isPickingBackup, allowedContentTypes: [.daijinBackup]) { result in
            switch result {
            case .success(let url): model.openBackup(url)
            case .failure: model.problem = "That file couldn’t be opened. Try again."
            }
        }
    }

    private var isSearching: Bool { !typed.trimmingCharacters(in: .whitespaces).isEmpty }

    private var found: [Setting] {
        WordSearch.matches(typed, in: Setting.allCases.filter { $0.isOffered(in: model) }, name: \.name) { $0.words + [$0.group.rawValue] }
    }

    @ViewBuilder
    private func group(_ group: Setting.Group) -> some View {
        let settings = group.settings.filter { $0.isOffered(in: model) }
        if !settings.isEmpty {
            GroupHeading(group.rawValue)
            ForEach(settings) { row($0) }
            if group == .notifications, model.permission.isDenied { NotificationsOff() }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(_ setting: Setting) -> some View {
        switch setting {
        case .look:
            Picker(setting.name, selection: Bindable(model.preferences).look) {
                ForEach(Preferences.Look.allCases) { Text($0.name).tag($0) }
            }
            .tint(Color.secondaryInk)
            .accessibilityIdentifier(setting.identifier)
        case .haptics:
            Toggle(setting.name, isOn: Bindable(model.preferences).hasHaptics)
                .tint(Color.secondaryInk)
                .accessibilityIdentifier(setting.identifier)
        case .account:
            button(setting) {
                dismiss()
                model.social.wantsAccount = model.social.isSignedIn
                model.tab = .friends
            }
        case .restore: button(setting) { isPickingBackup = true }
        case .openDemo: button(setting) { leave { await model.startWithDemo() } }
        case .switchPersonal: button(setting) { leave { await model.startPersonal() } }
        case .clearDemo: clearing
        default:
            NavigationLink(value: setting) { label(setting) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(setting.identifier)
        }
    }

    private func button(_ setting: Setting, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(setting) }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(setting.identifier)
    }

    private func label(_ setting: Setting) -> some View { SettingLabel(name: setting.name, state: setting.state(in: model, figures)) }

    private var clearing: some View {
        Button(Setting.clearDemo.name, role: .destructive) {
            Task {
                guard let count = await model.entriesAddedInDemo() else { return }
                addedInDemo = count
                isClearingDemo = true
            }
        }
        .foregroundStyle(.red)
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
        let loss = "Accounts, merchants and limits set here go too. Your own ledger isn’t affected."
        return switch addedInDemo {
        case 0: loss
        case 1: "You added 1 entry here. \(loss)"
        default: "You added \(addedInDemo) entries here. \(loss)"
        }
    }

    private func leave(_ change: @escaping () async -> Void) {
        dismiss()
        Task { await change() }
    }

    // MARK: - Pages

    @ViewBuilder
    private func page(_ setting: Setting) -> some View {
        switch setting {
        case .homeTowns: HomeTownsView()
        // Slot, engineer C: `case .closeFriends: CloseFriendsView()`
        case .audience: AudienceView()
        case .muted: MutedView()
        case .blocked: BlockedView()
        case .friendNotices: FriendNoticesView()
        case .photoReminder: PhotoReminderView()
        case .pickReminder: PickReminderView()
        case .weeklyReminder: NudgeView()
        case .billReminder: DueReminderView()
        case .quietHours: QuietHoursView()
        case .appIcon: AppIconPage()
        case .widget: WidgetPage()
        case .accounts: AccountsView()
        case .sources:
            SourcesView {
                dismiss()
                model.openReview()
            }
        case .merchants: MerchantMemoryView()
        case .storage: StorageView()
        case .spotlight, .privacy: PrivacyView(dismiss: dismiss)
        case .backup: BackupView()
        case .export: DataView()
        case .help: HelpView()
        case .report: ReportProblemView()
        case .about: AboutView()
        // Changed on the row itself.
        case .account, .look, .haptics, .restore, .openDemo, .switchPersonal, .clearDemo: EmptyView()
        }
    }

    /// Only what isn't in memory already. Each row stands without its figure meanwhile.
    private func load() async {
        await model.loadAtlas()
        figures.merchants = try? await model.store?.merchantRules().count
        let photos = await model.moments.size(), friends = await model.social.photoSizes()
        figures.photoBytes = photos + friends.friends + friends.copies
        if model.social.phase == .ready { await model.social.refreshBlocked() }
        guard !model.isDemo else { return }
        await model.gmail.load()
        await model.wallet.load()
        for messages in model.messages { await messages.load() }
    }
}

/// A setting's name, and how it stands at the right. Under it at the largest sizes.
struct SettingLabel: View {
    var name: String
    var state: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Text(name)
            if !isLarge { Spacer(minLength: Space.medium) }
            if let state {
                Text(state)
                    .foregroundStyle(Color.secondaryInk)
                    .monospacedDigit()
                    .multilineTextAlignment(isLarge ? .leading : .trailing)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, isLarge ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }
}

#if DEBUG
/// `-startTab money -settingsScreen` with a setting's identifier (`widget`,
/// `privacy`, `friend-notices`, `quiet-hours`, `who-sees-what`, `muted`,
/// `storage`, `backup`, `help`, `report`, `about`), `icon`, or `all` for the
/// list: that page of Settings, without tapping there. `-settingsQuery text`
/// types into the search. `-restoreScreen contents|password|working|done|failed`
/// opens that step of bringing a backup back; `contents` makes a real one of
/// this journal first.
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
