import DaijinCore
import Foundation
import Observation
import UIKit

/// Holds the open ledger and the summaries every screen shares.
///
/// All changes go through `perform`, which reloads the summaries afterwards, so
/// Home, Activity and Review always describe the same ledger state.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case opening
        case getStarted
        case ready
        case failed
    }

    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let undo: LedgerUndo?
        let ledger: LedgerKind
    }

    private(set) var phase = Phase.opening
    private(set) var ledger = LedgerKind.personal
    private(set) var now = Date.now
    private(set) var today: TodaySummary?
    /// The week or month Home shows. Always replaced as a whole, so the figures of
    /// one period never stand under the dates of another.
    private(set) var report: SpendingReport?
    /// How each credit card stands today, whichever period Home shows.
    private(set) var cards: [CardStanding] = []
    private(set) var reviewItems: [ReviewItem] = []
    private(set) var accounts: [Account] = []
    private(set) var categories: [SpendingCategory] = []
    /// Changes whenever the ledger might have. Screens reload when it does.
    private(set) var revision = 0
    private(set) var toast: Toast?
    /// Counts successful changes, to drive haptics.
    private(set) var successes = 0
    /// A problem to show the user. Never contains amounts or merchant names.
    var problem: String?
    /// Screens that could show `problem`, frontmost last. Managed by `presentsProblems()`.
    var problemPresenters: [UUID] = []

    /// Set to bring a tab forward from elsewhere, such as Settings.
    var requestedTab: MainTabs.Destination?
    /// The weekly reminder was tapped. Home shows the week and clears this.
    var wantsWeek = false
    /// The same for the reminder of a bill, which shows on this month's Home.
    var wantsBills = false

    let calendar = Calendar.autoupdatingCurrent
    let gmail: GmailModel
    let wallet: WalletModel
    let sms: MessageModel
    let mail: MessageModel
    let walletNotices: MessageModel
    let bankNotices: MessageModel
    /// Everything an automation on this iPhone hands over, apart from taps.
    var messages: [MessageModel] { [sms, mail, walletNotices, bankNotices] }
    let statements = StatementModel()
    let nudge: NudgeModel
    let dueReminder: DueReminderModel

    @ObservationIgnored private var vault: LedgerVault?
    /// Shared by the screen and by an automation that may run at the same moment.
    @ObservationIgnored private var opening: Task<LedgerVault, any Error>?
    @ObservationIgnored private var isChanging = false
    @ObservationIgnored private let configuration: LaunchConfiguration
    /// The last period asked for, while it loads.
    @ObservationIgnored private var requestedPeriod: SpendingPeriod?
    private static let ledgerKey = "activeLedger"
    private static let unitKey = "homeUnit"

    init(configuration: LaunchConfiguration) {
        self.configuration = configuration
        gmail = configuration.gmail
        wallet = configuration.wallet
        sms = configuration.sms
        mail = configuration.mail
        walletNotices = configuration.walletNotices
        bankNotices = configuration.bankNotices
        nudge = NudgeModel(defaults: configuration.defaults, delivery: NotificationNudges())
        dueReminder = DueReminderModel(defaults: configuration.defaults, delivery: NotificationDues())
        gmail.app = self
        wallet.app = self
        for messages in messages { messages.app = self }
        statements.app = self
    }

    var isDemo: Bool { ledger == .demo }

    /// The active ledger. Only read once the app is past `opening`.
    var store: LedgerStore? { vault?.store(for: ledger) }

    /// Where real sources write, even while the sample is on screen.
    var personalStore: LedgerStore? { vault?.personal }

    var spendingAccounts: [Account] { accounts.filter { !$0.isArchived } }

    // MARK: - Opening

    func open() async {
        do {
            let vault = try await openVault()
            await takeInWaiting()
            switch configuration.defaults.string(forKey: Self.ledgerKey).flatMap(LedgerKind.init) {
            case .demo?:
                try await vault.loadDemo(calendar: calendar)
                try await show(.demo)
            case .personal?:
                try await show(.personal)
            case nil:
                // A ledger with entries is never hidden behind onboarding.
                if try await vault.personal.entryCount() > 0 {
                    try await show(.personal)
                } else {
                    phase = .getStarted
                }
            }
        } catch {
            // An automation can start the app on a locked iPhone. That is no
            // failure: `unlocked` opens the ledger as soon as it can be read.
            phase = UIApplication.shared.isProtectedDataAvailable ? .failed : .opening
        }
        await nudge.extend(calendar: calendar)
    }

    /// The iPhone was unlocked, so the ledger can be read again.
    func unlocked() async {
        if phase == .opening || phase == .failed { await open() } else { await takeInWaiting() }
    }

    private func openVault() async throws -> LedgerVault {
        if let vault { return vault }
        let directory = configuration.ledgerDirectory
        let task = opening ?? Task.detached { try LedgerVault(directory: directory) }
        opening = task
        defer { opening = nil }
        let opened = try await task.value
        if vault == nil { vault = opened }
        return vault ?? opened
    }

    /// Moves waiting taps, messages and notifications into the personal ledger. While the
    /// iPhone is locked they stay where they are, and the next unlock or launch
    /// continues.
    func takeInWaiting() async {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        do {
            let store = try await openVault().personal
            // One source that can't be read must not hold up the others. What
            // failed is still in its file, and Settings says how many wait.
            var hasChanged = false
            do { hasChanged = try await wallet.takeIn(to: store) } catch { await wallet.load() }
            for messages in messages {
                do { hasChanged = try await messages.takeIn(to: store) || hasChanged } catch { await messages.load() }
            }
            if hasChanged, phase == .ready, ledger == .personal { try await reload() }
        } catch {
            // Still locked, or not readable now. The next launch tries again.
        }
    }

    func startWithDemo() async {
        // A reminder tapped before this must not lead away from the sample again.
        wantsWeek = false
        wantsBills = false
        await attemptAlone {
            guard let vault else { return }
            try await vault.loadDemo(calendar: calendar)
            try await show(.demo)
        }
    }

    func startPersonal() async {
        await attemptAlone { try await show(.personal) }
    }

    private func show(_ kind: LedgerKind) async throws {
        guard let vault else { return }
        // Load first: one ledger's numbers must never appear under the other's name.
        // The other ledger may live in another time, so it starts at its own now.
        let store = vault.store(for: kind)
        // A tapped reminder is about the week, whatever was open last.
        requestedPeriod = SpendingPeriod(wantsWeek ? .week : homeUnit, containing: try await store.currentDate(), calendar: calendar)
        let summaries = try await loadSummaries(from: store)
        ledger = kind
        toast = nil
        apply(summaries)
        configuration.defaults.set(kind.rawValue, forKey: Self.ledgerKey)
        phase = .ready
    }

    private func returnToStart() {
        configuration.defaults.removeObject(forKey: Self.ledgerKey)
        toast = nil
        today = nil
        report = nil
        requestedPeriod = nil
        cards = []
        reviewItems = []
        phase = .getStarted
    }

    // MARK: - Reading

    /// Picks up a new day or week when the app returns to the foreground.
    func refresh() async {
        guard phase == .ready else { return }
        await nudge.extend(calendar: calendar)
        await takeInWaiting()
        await attempt { try await reload() }
    }

    private struct Summaries {
        var now: Date
        var today: TodaySummary
        var askedPeriod: SpendingPeriod?
        var report: SpendingReport
        var cards: [CardStanding]
        var reviewItems: [ReviewItem]
        var accounts: [Account]
        var categories: [SpendingCategory]
    }

    private func loadSummaries(from store: LedgerStore) async throws -> Summaries {
        let before = now, now = try await store.currentDate()
        let asked = requestedPeriod
        var period = asked ?? SpendingPeriod(homeUnit, containing: now, calendar: calendar)
        // Whoever was looking at the current month still is after it ends.
        if period.contains(before), before < now, !period.contains(now) {
            period = SpendingPeriod(period.unit, containing: now, calendar: calendar)
        }
        return Summaries(
            now: now,
            today: try await store.today(now: now, calendar: calendar),
            askedPeriod: asked,
            report: try await store.spendingReport(for: period, now: now, calendar: calendar),
            cards: try await store.cardStandings(),
            reviewItems: try await store.reviewItems(now: now),
            accounts: try await store.accounts(includingArchived: true),
            categories: try await store.categories()
        )
    }

    private func apply(_ summaries: Summaries) {
        now = summaries.now
        today = summaries.today
        if let requestedPeriod, requestedPeriod != summaries.askedPeriod {
            // Another period was asked for meanwhile, and is on its way.
            Task { await show(requestedPeriod) }
        } else {
            report = summaries.report
            requestedPeriod = summaries.report.period
        }
        cards = summaries.cards
        // Reminders are about the user's own bills, never the sample's.
        if ledger == .personal { Task { await dueReminder.follow(summaries.cards, calendar: calendar) } }
        reviewItems = summaries.reviewItems
        accounts = summaries.accounts
        categories = summaries.categories
        revision += 1
    }

    private func reload() async throws {
        guard let store else { return }
        let summaries = try await loadSummaries(from: store)
        // The user may have switched ledgers while these were loading.
        guard store.kind == ledger else { return }
        apply(summaries)
    }

    // MARK: - Home's period

    /// Week or month, as the user last left it.
    private var homeUnit: SpendingPeriod.Unit {
        configuration.defaults.string(forKey: Self.unitKey).flatMap(SpendingPeriod.Unit.init) ?? .month
    }

    /// Shows another week or month on Home. The last one asked for wins. Only the
    /// user's own choice between the two is remembered.
    func show(_ period: SpendingPeriod, remembersUnit: Bool = false) async {
        guard let store, period.interval.start <= now else { return }
        if remembersUnit { configuration.defaults.set(period.unit.rawValue, forKey: Self.unitKey) }
        requestedPeriod = period
        await attempt {
            let loaded = try await store.spendingReport(for: period, now: now, calendar: calendar)
            guard requestedPeriod == period, store.kind == ledger else { return }
            report = loaded
        }
    }

    /// A report for a page opened from Home. Says why when there is none.
    func loadReport(for period: SpendingPeriod) async -> SpendingReport? {
        if let report, report.period == period { return report }
        var loaded: SpendingReport?
        await attempt { loaded = try await store?.spendingReport(for: period, now: now, calendar: calendar) }
        return loaded
    }

    /// A source added or removed something, so the screens catch up.
    func ledgerChangedOutside() async {
        await attempt { try await vault?.updateBackupPolicy() }
        guard phase == .ready else { return }
        await attempt { try await reload() }
    }

    // MARK: - Changing

    /// Runs one change, reloads, and offers undo when there is one.
    ///
    /// Returns whether the change was saved. A second tap while one is running
    /// is ignored, so nothing is recorded twice.
    @discardableResult
    func perform(
        _ message: String?,
        _ change: @Sendable (LedgerStore) async throws -> LedgerUndo?
    ) async -> Bool {
        if case .saved = await run(message, change) { true } else { false }
    }

    private enum Outcome {
        case saved, ignored
        case failed(any Error)
    }

    private func run(
        _ message: String?,
        _ change: @Sendable (LedgerStore) async throws -> LedgerUndo?
    ) async -> Outcome {
        guard let store, !isChanging else { return .ignored }
        isChanging = true
        defer { isChanging = false }

        let undo: LedgerUndo?
        do {
            undo = try await change(store)
        } catch {
            report(error)
            return .failed(error)
        }
        // From here the change is saved, whatever happens to the screen.
        successes += 1
        if let message {
            toast = Toast(message: message, undo: undo, ledger: store.kind)
        }
        await refreshAfterSaving()
        return .saved
    }

    private func refreshAfterSaving() async {
        do {
            try await reload()
        } catch {
            problem = "Your change was saved, but the screen couldn’t update. Unlock your iPhone and reopen Daijin."
        }
    }

    func undo(_ toast: Toast) async {
        // The offer goes at once, so a second tap finds nothing to undo.
        guard let undo = toast.undo, self.toast?.id == toast.id else { return }
        self.toast = nil
        // The screens may still be catching up with the change itself.
        while isChanging {
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
        guard toast.ledger == ledger else { return }
        let outcome = await run("Undone") { store in
            try await store.undo(undo)
            return nil
        }
        guard case .failed(let error) = outcome else { return }
        // Keep the offer after a passing failure: it is the only way back. When
        // the ledger itself refuses, trying again can't help.
        self.toast = error is LedgerError ? nil : toast
    }

    func dismissToast(_ id: Toast.ID) {
        if toast?.id == id { toast = nil }
    }

    private func attempt(ifInterrupted message: String? = nil, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            report(error, message)
        }
    }

    /// For changes of a whole ledger. Waits for a running change instead of
    /// racing it, and holds back new ones until it is done.
    private func attemptAlone(ifInterrupted message: String? = nil, _ work: () async throws -> Void) async {
        while isChanging {
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
        isChanging = true
        defer { isChanging = false }
        await attempt(ifInterrupted: message, work)
    }

    func report(_ error: any Error, _ message: String? = nil) {
        // Work that was called off, such as leaving a screen while it loads.
        if error is CancellationError { return }
        problem = message ?? (error as? LedgerError)?.errorDescription ?? (error as? StatementError)?.errorDescription
            ?? "Daijin couldn’t read or save its ledger. Unlock your iPhone and try again. Nothing was changed."
    }

    // MARK: - Demo and erase

    /// `nil` when the count could not be read, in which case the reason is shown.
    func entriesAddedInDemo() async -> Int? {
        var count: Int?
        await attempt { count = try await vault?.entriesAddedInDemo() }
        return count
    }

    func clearDemo(keepingMyEntries: Bool) async {
        let interrupted = "Clearing the sample data didn’t finish. Your own ledger is safe. Unlock your iPhone and clear it again."
        await attemptAlone(ifInterrupted: interrupted) {
            guard let vault else { return }
            var kept = 0
            if keepingMyEntries { kept = try await vault.keepEntriesAddedInDemo(calendar: calendar) }
            try await vault.clearDemo()
            if try await vault.personal.entryCount() > 0 {
                try await show(.personal)
                toast = Toast(
                    message: kept > 0 ? "Sample data cleared. Your entries were kept." : "Sample data cleared",
                    undo: nil,
                    ledger: .personal
                )
            } else {
                returnToStart()
            }
        }
    }

    /// Leaves nothing on this iPhone, including anything typed into the sample.
    func eraseEverything() async {
        let interrupted = "Erasing didn’t finish, so some entries may still be here. Unlock your iPhone and erase again."
        await attemptAlone(ifInterrupted: interrupted) {
            guard let vault else { return }
            await gmail.load()
            // Every source refuses new payments until the ledger is empty.
            var erase = {
                try await vault.clearDemo()
                try await vault.personal.eraseAllRecords()
            }
            for messages in messages {
                let inner = erase
                erase = { try await messages.forget(whileErasing: inner) }
            }
            try await wallet.forget(whileErasing: erase)
            gmail.forget()
            statements.forget()
            await nudge.forget(calendar: calendar)
            await dueReminder.forget(calendar: calendar)
            try await vault.updateBackupPolicy()
            returnToStart()
        }
    }
}
