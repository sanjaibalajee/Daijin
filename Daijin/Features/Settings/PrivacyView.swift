import DaijinCore
import SwiftUI

/// Who sees what, as switches, and the way to what stays here and what leaves.
struct PrivacyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(rowsSetHeight: true) {
            CatView(pose: .privacy).frame(width: 180).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
            if model.social.isOffered { SettingLink(.audience) }
            if model.isMoneyShown {
                MoneyLockSwitch().frame(minHeight: Row.height)
                AmountsSwitch().frame(minHeight: Row.height)
            }
            SettingSwitch(.spotlight, isOn: Binding { model.spotlight.isOn } set: { model.spotlight.setOn($0) })
                .accessibilityHint("Never amounts, friends, who was there or visits set to “Only me”")
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("privacy-spotlight")
            Gap()
            SettingLink(.leaves)
        }
        .navigationTitle(Setting.privacy.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Face ID or the passcode before Money.
struct MoneyLockSwitch: View {
    @Environment(AppModel.self) private var model

    private var lock: MoneyLock { model.moneyLock }

    var body: some View {
        // The sample has nothing to hide.
        if !model.isDemo {
            SettingSwitch(.moneyLock, isOn: Binding { lock.isOn } set: { isOn in Task { await lock.turn(on: isOn) } })
                .disabled(lock.isAsking)
                .accessibilityHint("With Face ID or your passcode")
                .accessibilityIdentifier("money-lock-toggle")
            if let message = lock.message {
                Text(message)
                    .foregroundStyle(Color.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("money-lock-problem")
            }
        }
    }
}

/// What a visit cost, on the pages that are shown to others.
struct AmountsSwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingSwitch(.amounts, isOn: Binding { model.preferences.showsAmounts } set: { isOn in
            Task {
                // Showing them is no way around the lock.
                if isOn, model.isMoneyLocked { guard await model.moneyLock.unlock() else { return } }
                model.preferences.showsAmounts = isOn
            }
        })
        .accessibilityIdentifier("show-amounts-toggle")
    }
}

/// What stays on this iPhone, what goes to whom, for how long, and how to get
/// rid of it. Each line says what the code does: change one with the other, and
/// `web/privacy` with both.
struct LeavesView: View {
    /// Closes the sheet this page is in, before a jump to another tab.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(rowsSetHeight: true) {
            group("On this iPhone", [
                ("indianrupeesign", "What you paid, and your budget"),
                ("creditcard", "Your cards and accounts"),
                ("lock", "Visits set to “Only me”"),
                ("bookmark", "Your list of places to go"),
                ("figure.2.arms.open", "Who was with you"),
                ("trash", "Payments and visits you delete, for 30 more days"),
            ])
            group("In the iPhone’s own backup", model.leavesPaymentsOut ? [
                ("book", "Your visits and photos"),
                ("envelope", "Not your payments: some come from email"),
            ] : [("externaldrive", "A copy of all of it, if that backup is on")])
            if model.social.isOffered {
                group("Friends get", [
                    ("person.crop.circle", "Your name, handle, picture and the line about you"),
                    ("camera", "A visit’s photo, two hours later, or at once if it’s older than a day"),
                    ("mappin", "Its place, and where the photo was taken"),
                    ("clock", "When you were there"),
                    ("fork.knife", "What you had"),
                    ("pawprint", "Your paws, and “Want to go” on visits"),
                    ("star", "Your four favourites"),
                    ("envelope", "Replies and notes, only the one you write to"),
                    ("calendar", "Your plans and what you write on them, only the people on them"),
                ])
                group("Friends never get", [
                    ("location.slash", "Where you are right now"),
                    ("person.2.slash", "Whether they are a close friend, or muted"),
                ])
                group("Our server also keeps", [
                    ("heart", "Who your close friends are"),
                    ("bell", "Where Apple delivers this iPhone’s notifications, while they are on"),
                    ("bell.slash", "Whom you muted or hid, so they don’t notify you"),
                    ("arrow.uturn.backward", "A note, reply or line on a plan you take back, for 30 days at most"),
                    ("exclamationmark.bubble", "What you report, with a copy of it"),
                    ("at", "Your handle, for 90 days after you delete your account"),
                    ("hand.raised", "Whom you blocked, also for a year after they delete their account"),
                ])
            }
            group("Apple Maps is asked", [
                ("location", "What is near you when you take a photo"),
                ("magnifyingglass", "What you search for"),
            ])
            if model.gmail.isAvailable {
                group("Google is asked", [("envelope", "For your bank’s emails, if you connect Gmail")])
            }
            group("Never sent", [
                ("indianrupeesign", "Amounts"),
                ("creditcard", "Card and account numbers"),
                ("message", "Bank messages and emails"),
                ("chart.bar", "How you use Daijin"),
            ])
            deleting.frame(minHeight: Row.height)
            OwnerPageRows().frame(minHeight: Row.height)
        }
        .navigationTitle(Setting.leaves.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Read, never tapped.
    @ViewBuilder
    private func group(_ title: String, _ rows: [(symbol: String, words: String)]) -> some View {
        heading(title).frame(minHeight: Row.height)
        ForEach(rows, id: \.words) { row in
            HStack(spacing: Space.medium) {
                IconSlot(row.symbol)
                Text(row.words)
            }
            .frame(minHeight: Row.height)
            .accessibilityElement(children: .combine)
        }
        Gap()
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var deleting: some View {
        if !model.isDemo || model.social.phase == .ready { heading("Delete") }
        if !model.isDemo {
            NavigationLink("Everything on this iPhone", value: Setting.erase)
                .accessibilityIdentifier("privacy-erase")
        }
        if model.social.phase == .ready {
            Button("Your account and what friends see") {
                dismiss()
                model.social.wantsAccount = true
                model.tab = .friends
            }
            .accessibilityHint("Opens your account in Friends")
            .accessibilityIdentifier("privacy-account")
        }
    }
}

/// The pages of who publishes this build. Only what they have set.
struct OwnerPageRows: View {
    var body: some View {
        let pages = OwnerPages.ofThisBuild
        if let policy = pages.policy { Link("Privacy policy", destination: policy) }
        if let terms = pages.terms { Link("Terms", destination: terms) }
    }
}

extension OwnerPages {
    /// From `Config/Supabase.local.xcconfig`, by way of Info.plist.
    static var ofThisBuild: OwnerPages {
        func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        return OwnerPages(policy: value("DaijinPolicyPage"), terms: value("DaijinTermsPage"), support: value("DaijinSupportEmail"))
    }
}
