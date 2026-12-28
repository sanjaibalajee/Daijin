import DaijinCore
import Foundation
import Observation

/// One kind of automation, such as bank SMS or Wallet's notifications, as Settings
/// shows it, and the way in for each message. Works on the personal ledger only, whichever is open.
@Observable
final class MessageModel {
    enum Sample: Equatable { case running, worked, failed }

    private(set) var summary: SourceSummary?
    private(set) var isWorking = false
    private(set) var sample: Sample?
    /// Messages saved on this iPhone that the ledger hasn't taken in.
    private(set) var waiting = 0

    let channel: SourceChannel
    var isOn: Bool { summary != nil }

    /// Shortcuts can't react to a notification before iOS 27.
    var isSupported: Bool {
        guard channel.source == .notification else { return true }
        return if #available(iOS 27, *) { true } else { false }
    }

    @ObservationIgnored let inbox: MessageInbox
    @ObservationIgnored private let sampleDirectory: URL
    @ObservationIgnored weak var app: AppModel?
    /// Counts changes to whether messages are taken. An answer read from the
    /// ledger before a change says nothing about the time after it.
    @ObservationIgnored private var changes = 0

    init(inbox: MessageInbox, sampleDirectory: URL) {
        channel = inbox.channel
        self.inbox = inbox
        self.sampleDirectory = sampleDirectory
    }

    private var store: LedgerStore? { app?.personalStore }

    // MARK: - Messages

    /// Reads one message in memory. Returns `true` once its payment is safely on
    /// disk, `false` when there was nothing to keep, and throws otherwise.
    func save(_ read: (_ now: Date) -> BankDelivery.Reading) throws -> Bool {
        try keep(read) != nil
    }

    /// The same, handing back what was kept: parsed fields only.
    func keep(_ read: (_ now: Date) -> BankDelivery.Reading) throws -> BankDelivery? {
        guard inbox.isOn else { throw MessageInboxError.turnedOff }
        guard case .keep(let delivery) = read(.now) else { return nil }
        try inbox.save(delivery)
        return delivery
    }

    /// Moves waiting messages into the ledger. Returns whether it changed.
    func takeIn(to store: LedgerStore) async throws -> Bool {
        // Turning on or off takes care of the waiting messages itself.
        guard !isWorking else { return false }
        let started = changes
        let isConnected = try await store.sourceConnection(channel) != nil
        guard started == changes, !isWorking else { return false }
        try matchInbox(to: isConnected)
        guard isConnected else { return false }
        let added = try await store.importMessages(from: inbox)
        await load()
        return added > 0
    }

    /// The ledger remembers whether this source is on. The inbox only repeats that
    /// for times when the ledger is locked, so it is corrected on every launch.
    private func matchInbox(to isConnected: Bool) throws {
        if isConnected {
            try inbox.turnOn()
        } else {
            try inbox.turnOff()
            try inbox.empty()
        }
    }

    func trySample() async {
        sample = .running
        do {
            _ = try await MessageSample.run(channel, in: sampleDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
            sample = .worked
        } catch {
            sample = .failed
        }
    }

    func forgetSample() { sample = nil }

    // MARK: - Settings

    func load() async {
        do {
            summary = try await store?.sourceSummary(channel)
            waiting = isOn ? try inbox.waiting().count : 0
        } catch {
            app?.report(error)
        }
    }

    func turnOn() async {
        await work { [self] store in
            try await store.connectMessages(channel)
            try inbox.turnOn()
        }
    }

    func turnOff(removing: Bool) async {
        await work { [self] store in
            // Refuse new messages first, so none can slip in behind this.
            try inbox.turnOff()
            do {
                if removing { try inbox.empty() } else { try await store.importMessages(from: inbox) }
                try await store.disconnectSource(channel, removingEvidence: removing)
            } catch {
                // Still on, as far as the ledger is concerned.
                if let connection = try? await store.sourceConnection(channel) { try? matchInbox(to: connection.channel == channel) }
                throw error
            }
            sample = nil
        }
    }

    /// Around erasing the ledger: nothing may arrive meanwhile or come back later.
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
