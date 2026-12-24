import Foundation
import Synchronization

/// One bank message as it waits for the ledger, already reduced to parsed
/// fields. Its text was read in memory and is gone once this exists.
public struct BankDelivery: Hashable, Codable, Sendable, Identifiable, CustomStringConvertible {
    /// Made on this iPhone when the message was handed over, so the same file
    /// can't be added twice. Nothing in a message proves a second delivery.
    public var id: String
    public var receivedAt: Date
    /// `nil` when money seems to have moved but no format fits.
    var payment: ObservationCandidate?
    /// Optional, so a message saved by an earlier version still opens.
    var bill: BillNotice?
    var parserVersion: String

    public var description: String { "BankDelivery(private)" }

    public enum Reading: Sendable {
        case keep(BankDelivery)
        /// A code, an advert, a reminder. Nothing of it is stored.
        case drop(IgnoredReason)
    }

    public static func sms(_ text: String, sender: String?, receivedAt: Date) -> Reading {
        let id = UUID().uuidString
        let reading = BankMessageReader().read(BankMessage(text: text, sender: sender, receivedAt: receivedAt), id: id)
        return make(reading, id: id, receivedAt: receivedAt, version: BankMessageReader.version)
    }

    /// - Parameter sender: An address, or a name when Shortcuts passes no more.
    public static func mail(_ body: String, sender: String?, subject: String?, receivedAt: Date) -> Reading {
        let id = UUID().uuidString
        let mail = BankEmail(handedOver: body, sender: sender, subject: subject, id: id, scope: LedgerStore.mailScope, receivedAt: receivedAt)
        return make(BankEmailReader().read(mail), id: id, receivedAt: receivedAt, version: BankEmailReader.version)
    }

    /// What Wallet or a bank's app showed. A bank's app words it like its SMS.
    public static func notice(_ notice: PaymentNotice, from channel: SourceChannel) -> Reading {
        let id = UUID().uuidString
        guard channel == .walletNotice else {
            let message = BankMessage(text: notice.text, sender: notice.sender, receivedAt: notice.receivedAt)
            return make(BankMessageReader().read(message, id: id), id: id, receivedAt: notice.receivedAt, version: BankMessageReader.version)
        }
        return make(WalletNoticeReader().read(notice, id: id), id: id, receivedAt: notice.receivedAt, version: WalletNoticeReader.version)
    }

    private static func make(_ reading: AlertReading, id: String, receivedAt: Date, version: String) -> Reading {
        switch reading {
        case .payment(let candidate): .keep(.init(id: id, receivedAt: receivedAt, payment: candidate, parserVersion: candidate.parserVersion))
        case .bill(let bill): .keep(.init(id: id, receivedAt: receivedAt, payment: nil, bill: bill, parserVersion: bill.parserVersion))
        case .ignored(.unreadable): .keep(.init(id: id, receivedAt: receivedAt, payment: nil, parserVersion: version))
        case .ignored(let reason): .drop(reason)
        }
    }
}

public enum MessageInboxError: Error, Equatable, Sendable {
    /// This source isn't set up in Daijin, or was turned off.
    case turnedOff
    case notSaved
}

/// Where bank messages wait until the ledger can be opened, the way taps do in
/// `WalletInbox`. Each source has a folder of its own.
public final class MessageInbox: Sendable {
    public struct Waiting: Sendable {
        public let delivery: BankDelivery
        let file: URL
    }

    public let channel: SourceChannel
    private let folder: SealedFolder
    /// Turning off and saving never overlap.
    private let lock = Mutex(())

    public init(directory: URL, channel: SourceChannel) {
        self.channel = channel
        folder = SealedFolder(directory: directory, suffix: "message")
    }

    public var isOn: Bool { lock.withLock { _ in folder.isOn } }

    public func turnOn() throws {
        try lock.withLock { _ in if !folder.isOn { try folder.turnOn(Data("{}".utf8)) } }
    }

    public func turnOff() throws {
        try lock.withLock { _ in try folder.turnOff() }
    }

    /// Returns only once the message is on disk. Anything else throws.
    public func save(_ delivery: BankDelivery) throws {
        try lock.withLock { _ in
            guard folder.isOn else { throw MessageInboxError.turnedOff }
            do {
                try folder.save(JSONEncoder().encode(delivery), as: delivery.id)
            } catch {
                throw MessageInboxError.notSaved
            }
        }
    }

    /// Messages that can be read now, oldest first. One the phone still keeps
    /// sealed stays where it is.
    public func waiting() throws -> [Waiting] {
        try lock.withLock { _ in
            try folder.files().compactMap { file in
                guard let data = try? Data(contentsOf: file) else { return nil }
                return Waiting(delivery: (try? JSONDecoder().decode(BankDelivery.self, from: data)) ?? damaged(file), file: file)
            }
            .sorted { ($0.delivery.receivedAt, $0.delivery.id) < ($1.delivery.receivedAt, $1.delivery.id) }
        }
    }

    func remove(_ waiting: Waiting) throws {
        try lock.withLock { _ in try folder.remove(waiting.file) }
    }

    /// Throws away everything that waits.
    public func empty() throws {
        try lock.withLock { _ in
            for file in try folder.files() { try folder.remove(file) }
        }
    }

    private var version: String {
        switch channel {
        case .walletNotice: WalletNoticeReader.version
        case .mail, .email: BankEmailReader.version
        case .sms, .bankNotice, .wallet: BankMessageReader.version
        }
    }

    /// Something was paid, even if the file no longer says what.
    private func damaged(_ file: URL) -> BankDelivery {
        BankDelivery(
            id: file.deletingPathExtension().lastPathComponent, receivedAt: SealedFolder.created(file), payment: nil,
            parserVersion: version
        )
    }
}
