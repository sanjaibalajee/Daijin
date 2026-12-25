import DaijinCore
import Foundation
import Observation

/// Apple Pay as Settings shows it, and the way in for taps. Works on the
/// personal ledger only, whichever ledger is open.
@Observable
final class WalletModel {
    enum Sample: Equatable { case running, worked, failed }

    private(set) var summary: SourceSummary?
    private(set) var isWorking = false
    private(set) var sample: Sample?
    /// Taps saved on this iPhone that the ledger hasn't taken in.
    private(set) var waiting = 0

    var isOn: Bool { summary != nil }
    var accountID: Account.ID? { summary?.connection.accountID }

    @ObservationIgnored let inbox: WalletInbox
    @ObservationIgnored private let sampleDirectory: URL
    @ObservationIgnored weak var app: AppModel?
    /// Counts changes to whether taps are taken. An answer read from the ledger
    /// before a change says nothing about the time after it.
    @ObservationIgnored private var changes = 0

    init(inbox: WalletInbox, sampleDirectory: URL) {
        self.inbox = inbox
        self.sampleDirectory = sampleDirectory
    }

    private var store: LedgerStore? { app?.personalStore }

    // MARK: - Taps

    /// Returns the tap once it is safely on disk, and throws otherwise.
    @discardableResult
    func save(amount: String?, merchant: String?, card: String?, time: Date?) throws -> WalletTap? {
        let now = Date.now
        var saved: WalletTap?
        try inbox.save {
            let tap = WalletTap(amountText: amount, merchantText: merchant, cardLabel: card, time: time, receivedAt: now, accountID: $0)
            saved = tap
            return tap
        }
        return saved
    }

    /// Moves waiting taps into the ledger. Returns whether it changed.
    func takeIn(to store: LedgerStore) async throws -> Bool {
        // Turning on or off takes care of the waiting taps itself.
        guard !isWorking else { return false }
        let started = changes
        let accountID = try await store.sourceConnection(.wallet)?.accountID
        guard started == changes, !isWorking else { return false }
        try matchInbox(to: accountID)
        guard accountID != nil else { return false }
        let added = try await store.importTaps(from: inbox)
        await load()
        return added > 0
    }

    /// The ledger remembers whether Apple Pay is on. The inbox only repeats that
    /// for times when the ledger is locked, so it is corrected on every launch.
    private func matchInbox(to accountID: Account.ID?) throws {
        if let accountID {
            try inbox.turnOn(for: accountID)
        } else {
            try inbox.turnOff()
            try inbox.empty()
        }
    }

    func trySample() async {
        sample = .running
        do {
            _ = try await WalletSample.run(in: sampleDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
            sample = .worked
        } catch {
            sample = .failed
        }
    }

    func forgetSample() { sample = nil }

    // MARK: - Settings

    func load() async {
        do {
            summary = try await store?.sourceSummary(.wallet)
            waiting = isOn ? try inbox.waiting().count : 0
        } catch {
            app?.report(error)
        }
    }

    /// Turns Apple Pay on, or moves it to another card from now on.
    func use(_ accountID: Account.ID) async {
        await work { [self] store in
            // Taps made for the earlier card go there first.
            if isOn { try await store.importTaps(from: inbox) }
            try await store.connectWallet(to: accountID)
            try inbox.turnOn(for: accountID)
        }
    }

    func turnOff(removingTaps: Bool) async {
        await work { [self] store in
            // Refuse new taps first, so none can slip in behind this.
            try inbox.turnOff()
            do {
                if removingTaps { try inbox.empty() } else { try await store.importTaps(from: inbox) }
                try await store.disconnectSource(.wallet, removingEvidence: removingTaps)
            } catch {
                // Still on, as far as the ledger is concerned.
                if let id = try? await store.sourceConnection(.wallet)?.accountID { try? matchInbox(to: id) }
                throw error
            }
            sample = nil
        }
    }

    /// Around erasing the ledger: no tap may arrive meanwhile or come back later.
    func forget(whileErasing erase: () async throws -> Void) async throws {
        isWorking = true
        changes += 1
        defer { isWorking = false }
        try inbox.turnOff()
        try inbox.empty()
        try await erase()
        summary = nil
        sample = nil
        waiting = 0
    }

    private func work(_ change: (LedgerStore) async throws -> Void) async {
        guard !isWorking, let store else { return }
        isWorking = true
        changes += 1
        do {
            try await change(store)
        } catch {
            app?.report(error)
        }
        isWorking = false
        await app?.ledgerChangedOutside()
        await load()
    }
}
