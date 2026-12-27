import DaijinCore
import Foundation

/// Whether Money is a part of the user's Daijin. The map and the journal work without it.
enum MoneyPart: String {
    /// Nobody asked yet. The tab is there and says what it would do.
    case undecided
    case on
    /// Put away by the user: no tab, no amounts and no reminders about money.
    /// Nothing is deleted, and what arrives is still kept.
    case hidden
}

extension AppModel {
    /// Money is in use. The sample always shows its own.
    var isMoneyOn: Bool { isDemo || preferences.money == .on }

    /// Whether there is a Money tab: also before the user decided.
    var isMoneyShown: Bool { isDemo || preferences.money != .hidden }

    /// Money is the user's own and may not be seen now. The sample has no secrets.
    var isMoneyLocked: Bool { !isDemo && moneyLock.isLocked }

    /// Whether the map, the Journal and what they open may show what a visit cost.
    var showsAmountsOutsideMoney: Bool { preferences.showsAmounts && isMoneyOn && !isMoneyLocked }

    /// Whoever has payments, cards or a source uses Money already, and isn't asked.
    func settleMoney() async {
        guard preferences.money == .undecided, let store = personalStore, await holdsMoney(store) else { return }
        // Decided meanwhile: that stands.
        if preferences.money == .undecided { preferences.money = .on }
    }

    private func holdsMoney(_ store: LedgerStore) async -> Bool {
        if let count = try? await store.entryCount(), count > 0 { return true }
        if let accounts = try? await store.accounts(includingArchived: true), accounts.contains(where: { $0.kind != .cash }) { return true }
        return (try? await connectedSources(of: store))?.isEmpty == false
    }

    func connectedSources(of store: LedgerStore) async throws -> Set<SourceChannel> {
        var found: Set<SourceChannel> = []
        for channel in SourceChannel.allCases {
            if let connection = try await store.sourceConnection(channel) { found.insert(connection.channel) }
        }
        return found
    }

    /// The user turned Money on or put it away. Called whenever that changes.
    func followMoneyPart() async {
        if !isMoneyShown { leaveMoney() }
        await extendNudge()
        if ledger == .personal { await dueReminder.follow(preferences.money == .hidden ? [] : cards, calendar: calendar) }
    }

    /// Nothing may lead to a tab that isn't there.
    func leaveMoney() {
        wantsWeek = false
        wantsBills = false
        moneyPath = []
        if tab == .money { tab = .map }
    }

    /// Schedules more of the weekly reminder, or takes it back while Money is
    /// put away. The day and time the user chose stay for when it returns.
    func extendNudge() async {
        if preferences.money == .hidden {
            await NotificationNudges().replace(with: [], calendar: calendar)
        } else {
            await nudge.extend(calendar: calendar)
        }
    }
}
