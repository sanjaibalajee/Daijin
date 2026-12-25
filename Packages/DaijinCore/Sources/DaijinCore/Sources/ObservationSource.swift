import Foundation

// Boundaries for every source. Adapters plug in here without changing the ledger.

/// The card or account a bank named in an alert, before the user has said which
/// of their accounts it is.
public struct AccountHint: Hashable, Codable, Sendable {
    public enum Instrument: String, Codable, Sendable {
        case card
        /// Its digits are the card's own. They never identify the bank account
        /// behind it, so the user says which one it draws from.
        case debitCard
        case account
    }

    public var issuer: Account.Issuer
    public var instrument: Instrument
    /// The digits printed last, exactly as shown. Never joined from separate
    /// groups. Empty when the alert names no number.
    public var digits: String

    public init(issuer: Account.Issuer, instrument: Instrument, digits: String) {
        self.issuer = issuer
        self.instrument = instrument
        self.digits = digits
    }

    /// Four digits at a known bank. Fewer could belong to several cards.
    var namesOneNumber: Bool { Account.isValidLastFour(digits) && issuer != .other }
}

/// A parsed payment that has not been matched to an entry yet.
///
/// Adapters parse in memory and hand over fields only. The raw message, email
/// or statement row must be discarded before this value is created.
public struct ObservationCandidate: Hashable, Codable, Sendable {
    public var source: PaymentObservation.Source
    public var transport: PaymentObservation.Transport
    public var sourceScope: String
    public var sourceItemID: String
    public var referenceKind: PaymentObservation.ReferenceKind?
    public var referenceValue: String?
    /// The account the user bound to this source. `nil` needs their help.
    public var accountID: Account.ID?
    /// What the bank called the account, used to find `accountID`.
    public var accountHint: AccountHint?
    public var kind: LedgerEntry.Kind
    public var paymentMethod: LedgerEntry.PaymentMethod
    /// Signed like a ledger entry: negative when money leaves the account.
    public var amount: Money
    public var merchantText: String
    public var status: LedgerEntry.Lifecycle
    public var eventAt: Date
    /// `false` when the source gave a date without a time, or neither.
    public var isEventTimeExact: Bool
    public var receivedAt: Date
    /// A forwarded email, where `receivedAt` is the second the bank sent it.
    /// Optional, so payments held by an earlier version still open.
    public var isSentToTheSecond: Bool?
    public var parserVersion: String
    /// The reading is not trusted enough to count without the user.
    public var needsCheck: Bool
    /// What the bank printed about the card itself. Optional for the same reason.
    public var cardFigures: CardFigures?

    public init(
        source: PaymentObservation.Source,
        transport: PaymentObservation.Transport,
        sourceScope: String,
        sourceItemID: String,
        referenceKind: PaymentObservation.ReferenceKind? = nil,
        referenceValue: String? = nil,
        accountID: Account.ID?,
        accountHint: AccountHint? = nil,
        kind: LedgerEntry.Kind = .purchase,
        paymentMethod: LedgerEntry.PaymentMethod = .card,
        amount: Money,
        merchantText: String,
        status: LedgerEntry.Lifecycle,
        eventAt: Date,
        isEventTimeExact: Bool = true,
        receivedAt: Date,
        isSentToTheSecond: Bool? = nil,
        parserVersion: String,
        needsCheck: Bool = false,
        cardFigures: CardFigures? = nil
    ) {
        self.source = source
        self.transport = transport
        self.sourceScope = sourceScope
        self.sourceItemID = sourceItemID
        self.referenceKind = referenceKind
        self.referenceValue = referenceValue
        self.accountID = accountID
        self.accountHint = accountHint
        self.kind = kind
        self.paymentMethod = paymentMethod
        self.amount = amount
        self.merchantText = merchantText
        self.status = status
        self.eventAt = eventAt
        self.isEventTimeExact = isEventTimeExact
        self.receivedAt = receivedAt
        self.isSentToTheSecond = isSentToTheSecond
        self.parserVersion = parserVersion
        self.needsCheck = needsCheck
        self.cardFigures = cardFigures
    }
}

/// An item that produced no payment, remembered by ID so it is not fetched again.
public struct IgnoredItem: Hashable, Sendable {
    public var sourceItemID: String
    public var reason: IgnoredReason
    public var parserVersion: String

    public init(sourceItemID: String, reason: IgnoredReason, parserVersion: String) {
        self.sourceItemID = sourceItemID
        self.reason = reason
        self.parserVersion = parserVersion
    }
}

/// Why an item is not a payment. A code only: nothing from the item itself.
public enum IgnoredReason: String, Codable, Sendable, CaseIterable {
    case oneTimePassword
    case decline
    case upcoming
    case cardRepayment
    case statement
    case moneyIn
    case notAPayment
    /// Not from a bank Daijin reads.
    case unrelated
    /// Deleted from the mailbox before it could be read.
    case gone
    /// Looks like a payment, but no format fits.
    case unreadable

    /// Read again after a parser update, which may find a payment after all.
    static let worthRetrying: [String] = [unreadable, notAPayment, statement, moneyIn, cardRepayment].map(\.rawValue)
}

/// Where a source stands, in terms Settings can show directly. Each case has
/// its own remedy, so no two problems look the same.
public enum SourceStatus: Hashable, Sendable {
    case notConnected
    /// Connected, but the user has not agreed to import anything yet.
    case readyToPreview
    /// Nothing from a bank has ever arrived.
    case waitingForFirstAlert(lastSuccess: Date?)
    /// Bank mail arrives, but none of it was a payment.
    case noMatches(lastSuccess: Date?)
    case needsReview(count: Int, lastSuccess: Date?)
    /// Everything imported is matched to a purchase.
    case ready(lastSuccess: Date?)
    /// An import stopped partway and can continue.
    case interrupted(lastSuccess: Date?)
    case offline(lastSuccess: Date?)
    case accessExpired(lastSuccess: Date?)
    /// Signed in, but without permission to read mail.
    case accessMissing
    case needsAttention(reason: String)
}

/// One page of candidates and the checkpoint to resume from after it is saved.
public struct ObservationPage: Sendable {
    public var candidates: [ObservationCandidate]
    /// Card bills, which wait for the user.
    public var bills: [BillNotice] = []
    /// Items read and set aside. Saved with the candidates so both are known.
    public var ignored: [IgnoredItem]
    /// `nil` once the whole window is processed.
    public var nextCheckpoint: String?
    /// Set on the last page only: everything up to here has been processed.
    public var completedThrough: Date?
    /// Set with it: where the stretch that is now complete began.
    public var coveredFrom: Date?

    public init(
        candidates: [ObservationCandidate],
        ignored: [IgnoredItem] = [],
        nextCheckpoint: String?,
        completedThrough: Date? = nil
    ) {
        self.candidates = candidates
        self.ignored = ignored
        self.nextCheckpoint = nextCheckpoint
        self.completedThrough = completedThrough
    }

    var itemCount: Int { candidates.count + bills.count + ignored.count }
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

/// Reads a statement file in memory and reports what it could not read. (Phase 4)
/// The file and its password are used once and never kept.
public protocol StatementReading: Sendable {
    func read(_ file: Data, password: String?, now: Date) throws -> StatementReadout
}

public struct StatementReadout: Sendable {
    public var layout: StatementLayout
    /// Recognizes the same file again. Says nothing about its content.
    public var fingerprint: String
    /// The digits printed last on the card or account number.
    public var digits: String?
    /// First and last day the statement covers.
    public var period: ClosedRange<Date>?
    public var rows: [StatementRow]
    public var totals: StatementTotals
    /// Rows and pages that were skipped. Any entry here blocks verification.
    public var unread: [UnreadPlace]

    public var candidates: [ObservationCandidate] { rows.map(\.candidate) }
    public var unreadablePositions: [String] { unread.map(\.position) }
    public var hint: AccountHint? {
        digits.map { AccountHint(issuer: layout.issuer, instrument: layout.isCard ? .card : .account, digits: $0) }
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
    /// Waiting, outside the ledger, for the user to say which account paid.
    case needsAccount
    /// Waiting, outside the ledger, for the user to say how much it was.
    case needsAmount
    /// Not a payment. What it said about a card waits in Review.
    case noted
    case replay
}
