import Foundation

// Boundaries for Phases 2–5. Nothing in Phase 1 conforms to these: Gmail,
// Wallet, SMS and statement adapters plug in here without changing the ledger.

/// A parsed payment that has not been matched to an entry yet.
///
/// Adapters parse in memory and hand over fields only. The raw message, email
/// or statement row must be discarded before this value is created.
public struct ObservationCandidate: Hashable, Sendable {
    public var source: PaymentObservation.Source
    public var transport: PaymentObservation.Transport
    public var sourceScope: String
    public var sourceItemID: String
    public var referenceKind: PaymentObservation.ReferenceKind?
    public var referenceValue: String?
    /// The account the user bound to this source. `nil` needs their help.
    public var accountID: Account.ID?
    /// Signed like a ledger entry: negative when money leaves the account.
    public var amount: Money
    public var merchantText: String
    public var status: LedgerEntry.Lifecycle
    public var eventAt: Date
    public var receivedAt: Date
    public var parserVersion: String

    public init(
        source: PaymentObservation.Source,
        transport: PaymentObservation.Transport,
        sourceScope: String,
        sourceItemID: String,
        referenceKind: PaymentObservation.ReferenceKind? = nil,
        referenceValue: String? = nil,
        accountID: Account.ID?,
        amount: Money,
        merchantText: String,
        status: LedgerEntry.Lifecycle,
        eventAt: Date,
        receivedAt: Date,
        parserVersion: String
    ) {
        self.source = source
        self.transport = transport
        self.sourceScope = sourceScope
        self.sourceItemID = sourceItemID
        self.referenceKind = referenceKind
        self.referenceValue = referenceValue
        self.accountID = accountID
        self.amount = amount
        self.merchantText = merchantText
        self.status = status
        self.eventAt = eventAt
        self.receivedAt = receivedAt
        self.parserVersion = parserVersion
    }
}

/// Where a source stands, in terms Settings can show directly.
public enum SourceStatus: Hashable, Sendable {
    case notConnected
    case ready(lastSuccess: Date?)
    case needsAttention(reason: String)
}

/// One page of candidates and the checkpoint to resume from after it is saved.
public struct ObservationPage: Sendable {
    public var candidates: [ObservationCandidate]
    public var nextCheckpoint: String?

    public init(candidates: [ObservationCandidate], nextCheckpoint: String?) {
        self.candidates = candidates
        self.nextCheckpoint = nextCheckpoint
    }
}

/// A source Daijin asks for new items, such as Gmail. (Phase 2)
public protocol PullingObservationSource: Sendable {
    var source: PaymentObservation.Source { get }
    func status() async -> SourceStatus
    func page(after checkpoint: String?) async throws -> ObservationPage
    func disconnect() async throws
}

/// Turns one delivered text into a candidate, or `nil` when it is not a payment
/// (an OTP, an advert, a reminder). Used by SMS, paste and email. (Phases 2, 3, 5)
public protocol ObservationParsing: Sendable {
    var version: String { get }
    func candidate(from text: String, receivedAt: Date, accountID: Account.ID?) throws -> ObservationCandidate?
}

/// Reads a statement file and reports what it could not read. (Phase 4)
public protocol StatementReading: Sendable {
    func read(_ file: Data, accountID: Account.ID) throws -> StatementReadout
}

public struct StatementReadout: Sendable {
    public var candidates: [ObservationCandidate]
    /// Row or page positions that were skipped. Any entry here blocks verification.
    public var unreadablePositions: [String]

    public init(candidates: [ObservationCandidate], unreadablePositions: [String]) {
        self.candidates = candidates
        self.unreadablePositions = unreadablePositions
    }
}

/// Matches candidates to entries, or queues them for Review. (Phase 2)
public protocol ObservationMatching: Sendable {
    func ingest(_ candidate: ObservationCandidate) async throws -> IngestOutcome
}

public enum IngestOutcome: Hashable, Sendable {
    case created(LedgerEntry.ID)
    case attached(LedgerEntry.ID)
    case needsReview(LedgerEntry.ID)
    case replay
}
