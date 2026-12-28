import DaijinCore
import SwiftUI

/// Everything about Money: where payments come from, what Daijin knows of
/// them, who may look, and whether Money is there at all.
struct MoneySettingsView: View {
    /// Closes the sheet this page is in, before the tab under it goes away.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model
    @State private var figures = SettingsFigures()
    @State private var isBudgeting = false
    @State private var isPuttingAway = false

    var body: some View {
        Page(rowsSetHeight: true) {
            if model.isMoneyShown {
                MoneyBackupNotice()
                ForEach([Setting.sources, .accounts].filter { $0.isOffered(in: model, figures) }) { SettingLink($0, figures) }
                Button { isBudgeting = true } label: { SettingLabel(setting: .budget) }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier(Setting.budget.identifier)
                ForEach([Setting.merchants, .shopsWithoutVisits].filter { $0.isOffered(in: model, figures) }) { SettingLink($0, figures) }
                if !model.isDemo {
                    BillReminderRows().frame(minHeight: Row.height)
                    if model.permission.isDenied { NotificationsOff().frame(minHeight: Row.height) }
                }
                Gap()
                MoneyLockSwitch().frame(minHeight: Row.height)
                AmountsSwitch().frame(minHeight: Row.height)
            }
            if !model.isDemo {
                SettingSwitch(.moneyPart, isOn: Binding { model.isMoneyShown } set: { isOn in
                    if isOn { model.preferences.money = .on } else { isPuttingAway = true }
                })
                    .frame(minHeight: Row.height)
                    .accessibilityIdentifier("show-money-toggle")
                    .confirmationDialog("Put Money away?", isPresented: $isPuttingAway, titleVisibility: .visible) {
                        Button("Put away", action: putAway)
                    } message: {
                        Text("The tab, amounts and reminders about money go. Your payments stay on this iPhone, and new ones are still kept.")
                    }
            }
            if !model.isMoneyShown {
                Text("Your payments are still here, and new ones are kept.")
                    .type(.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: Row.height)
                    .accessibilityIdentifier("money-hidden-note")
                CatView(pose: .wallet).frame(width: 156).frame(maxWidth: .infinity).padding(.vertical, Space.large)
            }
        }
        .motion(Motion.move, value: [model.isMoneyShown, model.dueReminder.reminder != nil])
        .followsNoticePermission()
        .navigationTitle(Setting.money.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isBudgeting) { BudgetEditor() }
        .task(id: model.revision) { figures = await model.settingsFigures() }
    }

    /// The tab goes from under this sheet, so the sheet goes first.
    private func putAway() {
        dismiss()
        Task {
            for _ in 0..<40 where FrontScreen.covered != nil { try? await Task.sleep(for: .milliseconds(50)) }
            model.preferences.money = .hidden
        }
    }
}

/// Says once that the iPhone's own backup has no payments in it, with the one
/// button that puts them somewhere safe. Nothing shows where that isn't so.
struct MoneyBackupNotice: View {
    @Environment(AppModel.self) private var model
    @State private var isBackingUp = false

    var body: some View {
        if model.needsMoneyBackup || isBackingUp {
            VStack(alignment: .leading, spacing: Space.small) {
                HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
                    IconSlot("externaldrive", tint: .iris)
                    Text("Your iPhone’s own backup leaves payments out, because some come from email.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Space.small) {
                    Button { isBackingUp = true } label: { Text("Back up").fontWeight(.semibold).frame(minHeight: Row.target - 14) }
                        .buttonStyle(.quietCapsule(.iris))
                        .accessibilityIdentifier("money-backup")
                    Button { model.preferences.hasDeclinedMoneyBackup = true } label: { Text("Not now").frame(minHeight: Row.target - 14) }
                        .buttonStyle(.quietCapsule)
                        .accessibilityIdentifier("money-backup-later")
                }
                .padding(.leading, Row.iconWidth + Space.medium)
            }
            .padding(.vertical, Space.medium)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("money-backup-notice")
            .sheet(isPresented: $isBackingUp) { MakeBackupView() }
        }
    }
}

extension AppModel {
    /// Payments are in no backup at all, and the user wasn't told or didn't say "Not now".
    var needsMoneyBackup: Bool {
        !isDemo && isMoneyOn && leavesPaymentsOut && preferences.lastMoneyBackupAt == nil && !preferences.hasDeclinedMoneyBackup
    }
}
