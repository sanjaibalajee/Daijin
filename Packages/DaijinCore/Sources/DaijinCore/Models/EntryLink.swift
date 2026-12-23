import Foundation

/// An explained relationship between two entries.
public struct EntryLink: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<EntryLink>

    public enum Kind: String, Codable, Sendable {
        /// `from` is the account money left, `to` is the account it reached.
        case transferCounterpart
        /// `from` is the refund, `to` is the original purchase.
        case refundOf
        /// Two entries that may describe the same payment.
        case possibleDuplicate
        /// `from` left the user's bank and may be what paid the card at `to`.
        case possibleTransfer
    }

    public enum State: String, Codable, Sendable {
        case open
        case accepted
        case dismissed
    }

    public let id: ID
    public var kind: Kind
    public var fromEntryID: LedgerEntry.ID
    public var toEntryID: LedgerEntry.ID
    public var state: State
    public var createdAt: Date

    public init(
        id: ID = .make(),
        kind: Kind,
        from: LedgerEntry.ID,
        to: LedgerEntry.ID,
        state: State,
        createdAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.fromEntryID = from
        self.toEntryID = to
        self.state = state
        self.createdAt = createdAt
    }
}
