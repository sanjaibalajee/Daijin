import BackgroundTasks
import DaijinCore
import Foundation
import Observation
import UIKit

/// The Gmail connection as Settings shows it. Works on the personal ledger only,
/// whichever ledger is open.
@Observable
final class GmailModel {
    enum Activity: Equatable {
        case connecting
        /// Reading mail, with how many messages have been looked at.
        case checking(Int)
        case saving
        case disconnecting

        /// Only work that can safely be cut short offers Stop.
        var canStop: Bool { if case .checking = self { true } else { false } }
    }

    private(set) var summary: SourceSummary?
    private(set) var preview: GmailPreview?
    private(set) var activity: Activity?
    /// Which account each named card would be filed under.
    private(set) var accounts: [AccountHint: Account.ID] = [:]
    /// The last sign-in came back without permission to read mail.
    private(set) var wasReadingRefused = false
    /// Counts finished imports, to drive haptics.
    private(set) var imports = 0

    /// `false` when this build has no OAuth client ID.
    var isAvailable: Bool { authorizer != nil }
    var isConnected: Bool { summary != nil }
    var status: SourceStatus {
        if summary == nil { return wasReadingRefused ? .accessMissing : .notConnected }
        return summary?.status ?? .notConnected
    }

    @ObservationIgnored private let authorizer: (any GmailAuthorizing)?
    @ObservationIgnored private let makeClient: (String) -> (any GmailFetching)?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Telling Google in the background that a connection is over.
    @ObservationIgnored private var goodbye: Task<Void, Never>?
    /// When it last checked by itself, so that a failure isn't repeated at once.
    @ObservationIgnored private var triedAt: Date?
    @ObservationIgnored weak var app: AppModel?

    /// Mail read less long ago than this is new enough.
    private static let freshness: TimeInterval = 15 * 60
    /// Whether mail is read at all, for a start in the background: there the
    /// ledger that knows it may be sealed.
    static let readsMailKey = "gmailReadsMail"

    init(authorizer: (any GmailAuthorizing)?, makeClient: @escaping (String) -> (any GmailFetching)?) {
        self.authorizer = authorizer
        self.makeClient = makeClient
    }

    static func live() -> GmailModel {
        let authorizer = GoogleAuthorizer()
        return GmailModel(authorizer: authorizer) { accountID in
            authorizer.map { GmailRESTClient(accountID: accountID, authorizer: $0) }
        }
    }

    private var store: LedgerStore? { app?.personalStore }

    // MARK: - Reading

    func load() async {
        do {
            try await read()
        } catch {
            // Sealed again meanwhile is no failure. It is read when the app comes forward.
            if UIApplication.shared.isProtectedDataAvailable { app?.report(error) }
        }
    }

    private func read() async throws {
        guard let store else { return }
        summary = try await store.sourceSummary(.email)
        UserDefaults.standard.set(summary?.connection.hasImported == true, forKey: Self.readsMailKey)
        var known: [AccountHint: Account.ID] = [:]
        let hints = (summary?.bindings.map(\.hint) ?? []) + (preview?.accounts ?? [])
        if let scope = summary?.connection.sourceScope {
            for hint in hints { known[hint] = try await store.account(for: hint, in: scope, of: .email) }
        }
        accounts = known
    }

    // MARK: - Connecting

    /// Shows Google's consent. Only ever called from the user's tap.
    func connect() {
        start(.connecting) { [self] in
            guard let store, let authorizer else { return }
            // An earlier goodbye ends with a sign-out, which mustn't hit this sign-in.
            await goodbye?.value
            let existing = summary.map { GmailAccount(id: $0.connection.sourceScope, email: $0.connection.label) }
            do {
                let account = try await SystemQuestion.during { try await authorizer.connect(expecting: existing) }
                do {
                    try await store.connectSource(.email, scope: account.id, label: account.email)
                } catch {
                    // Permission with nothing connected to it is handed back.
                    if existing == nil || summary == nil { try? await authorizer.revoke() }
                    throw error
                }
                // The mailbox is known from here, so its backup rule applies.
                await app?.ledgerChangedOutside()
                wasReadingRefused = false
            } catch GmailError.accessMissing {
                wasReadingRefused = true
                if let session = summary?.connection.session { try await store.recordProblem(.accessMissing, session: session) }
                return
            } catch GmailError.wrongAccount {
                app?.problem = "That’s a different Google account. Choose \(existing?.email ?? "the connected one"), or disconnect first."
                return
            } catch let error as GmailError {
                app?.problem = error == .offline
                    ? "Google couldn’t be reached. Check your connection and try again."
                    : "Google sign-in didn’t finish. Nothing was connected."
                return
            }
            await load()
            // Look first. Nothing is added until the user agrees.
            if summary?.connection.hasImported == true { try await check() } else { try await look() }
        }
    }

    /// Withdraws access and forgets the mailbox.
    func disconnect(removingEvidence: Bool) {
        halt()
        start(.disconnecting) { [self] in
            guard let store else { return }
            // Local first: importing ends even if Google can't be reached.
            try await store.disconnectSource(.email, removingEvidence: removingEvidence)
            preview = nil
            wasReadingRefused = false
            await app?.ledgerChangedOutside()
            await load()
            await revoke()
        }
    }

    /// After the ledger was erased, which already refuses any import still
    /// running. Google is told in the background, so erasing never waits for it.
    func forget() {
        halt()
        let wasConnected = summary != nil
        preview = nil
        wasReadingRefused = false
        summary = nil
        accounts = [:]
        UserDefaults.standard.removeObject(forKey: Self.readsMailKey)
        guard wasConnected else { return }
        goodbye = Task { await revoke() }
    }

    private func revoke() async {
        do {
            try await authorizer?.revoke()
        } catch {
            app?.problem = "Daijin forgot this account, but Google couldn’t be reached. Remove Daijin at myaccount.google.com/connections too."
        }
    }

    // MARK: - Importing

    /// - Parameter days: This month and the last when left out.
    func look(days: Int? = nil) {
        start(.checking(0)) { [self] in try await look(days: days) }
    }

    /// Reads mail from before the first import.
    func readEarlier() {
        start(.checking(0)) { [self] in
            _ = try await importer?.readEarlier { await self.report(checked: $0) }
            imports += 1
        }
    }

    func importPreview() {
        guard let preview else { return }
        start(.saving) { [self] in
            guard let importer else { return }
            try await importer.save(preview)
            self.preview = nil
            imports += 1
        }
    }

    func dismissPreview() { preview = nil }

    func refresh() {
        start(.checking(0)) { [self] in try await check() }
    }

    /// Checks by itself, after launch and whenever the app comes forward, if the
    /// last check is a while ago. Nobody asked, so nothing pops up when it
    /// fails: the status in Settings says why, and the next time tries again.
    func refreshIfStale(now: Date = .now) {
        Task { await checkIfStale(now: now) }
    }

    /// Returns once the check has begun, or none is due.
    private func checkIfStale(now: Date) async {
        guard isAvailable, activity == nil, triedAt.map({ now.timeIntervalSince($0) > 60 }) ?? true else { return }
        triedAt = now
        // Read even when nothing is due: Money asks whether Gmail is connected.
        do { try await read() } catch { return }
        guard let connection = summary?.connection, connection.hasImported, preview == nil, app?.isErasing == false else { return }
        // Only the user can mend these.
        if let problem = connection.problem, [.accessExpired, .accessMissing, .apiDisabled].contains(problem) { return }
        if let last = connection.lastSuccessAt, last <= now, now.timeIntervalSince(last) < Self.freshness { return }
        start(.checking(0), isQuiet: true) { [self] in try await check() }
    }

    // MARK: - While Daijin is closed

    /// Asks iOS for a moment later on. It decides when, and whether. iOS keeps
    /// one such request for an app, so this is the same one that friends' news
    /// ask for, made sooner: a photo is only asked for within half an hour.
    func schedule() {
        guard isAvailable, UserDefaults.standard.bool(forKey: Self.readsMailKey) else { return }
        let request = BGAppRefreshTaskRequest(identifier: FriendNotices.task)
        request.earliestBeginDate = .now + Self.freshness
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Reads new mail while Daijin is closed. On a locked iPhone the ledger is
    /// sealed, so nothing happens and the next moment tries again.
    func refreshInBackground() async {
        guard isAvailable, UserDefaults.standard.bool(forKey: Self.readsMailKey), await app?.openLedger() == true else { return }
        await checkIfStale(now: .now)
        guard let running = task else { return }
        // iOS wants the moment back: what was saved stays, and the next check goes on
        // from there. Nothing is written any more, or iOS would end Daijin for it.
        await withTaskCancellationHandler { await running.value } onCancel: { running.cancel() }
        guard running.isCancelled, task == running else { return }
        halt()
        app?.ledgerWasCutShort()
    }

    /// For pull to refresh, which shows its own progress until this returns.
    func refreshAndWait() async {
        refresh()
        await task?.value
    }

    /// Cuts the running import short. What was saved stays, and the next check
    /// continues from there.
    func stop() {
        halt()
        Task {
            try? await store?.endSourceSession(.email)
            await app?.ledgerChangedOutside()
            await load()
        }
    }

    private func halt() {
        task?.cancel()
        task = nil
        activity = nil
    }

    private func check() async throws {
        activity = .checking(0)
        try await importer?.refresh(progress: { await self.report(checked: $0) }, justPaid: { await self.askForPhoto(of: $0) })
    }

    /// The mail may be the first to tell of a payment, and then it opens the half
    /// hour for its photo, by the same rules as a bank's message.
    private func askForPhoto(of report: CaptureReport) async {
        // A photo taken before paying is tied to the payment first.
        await app?.keepJournal()
        await app?.capture.paymentReported(report, needsRememberedShop: true)
    }

    private func look(days: Int? = nil) async throws {
        activity = .checking(0)
        guard let importer else { return }
        let found = try await importer.preview(days: days) { await self.report(checked: $0) }
        try Task.checkCancellation()
        if found.payments.isEmpty, found.bills.isEmpty {
            // Nothing to agree to. Noting what was read is what tells "no alerts
            // yet" from "no payments".
            try await importer.save(found)
        } else {
            preview = found
        }
    }

    private func report(checked count: Int) {
        if activity?.canStop == true { activity = .checking(count) }
    }

    private var importer: GmailImporter? {
        guard let store, let connection = summary?.connection, let client = makeClient(connection.sourceScope) else { return nil }
        return GmailImporter(store: store, client: client, accountID: connection.sourceScope)
    }

    // MARK: - Accounts

    func file(_ hint: AccountHint, under accountID: Account.ID) {
        guard let scope = summary?.connection.sourceScope else { return }
        Task {
            do {
                try await store?.bind(hint, in: scope, of: .email, to: accountID)
                await app?.ledgerChangedOutside()
                await load()
            } catch {
                app?.report(error)
            }
        }
    }

    // MARK: - Work

    /// Runs one thing at a time. A second tap while busy does nothing.
    private func start(_ activity: Activity, isQuiet: Bool = false, _ work: @escaping () async throws -> Void) {
        guard self.activity == nil else { return }
        self.activity = activity
        task = Task {
            do {
                try await work()
            } catch is GmailError {
                // The ledger remembers the reason, and the status shows the remedy.
            } catch is CancellationError {
            } catch LedgerError.sourceSessionEnded {
            } catch {
                if !isQuiet { app?.report(error) }
            }
            // Stopped: whoever stopped it has already tidied up.
            guard !Task.isCancelled else { return }
            await app?.ledgerChangedOutside()
            await load()
            self.activity = nil
            task = nil
        }
    }
}
