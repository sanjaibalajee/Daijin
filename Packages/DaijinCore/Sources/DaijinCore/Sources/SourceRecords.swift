import Foundation
import GRDB

/// A connected mailbox and how far its import has got. Holds no credentials:
/// tokens stay in the sign-in SDK's Keychain item.
public struct SourceConnection: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "sourceConnection"

    public var source: PaymentObservation.Source
    /// The provider's stable account identifier. Item IDs are only unique within it.
    public var sourceScope: String
    /// The address shown to the user.
    public var label: String
    /// Writes carry this. A new one refuses everything still under way.
    public var sessionID: String
    /// The user agreed to import after seeing a preview.
    public var hasImported: Bool
    /// Where an unfinished window continues. `nil` when none is open.
    public var checkpoint: String?
    /// Everything received before this has been processed.
    public var completedThrough: Date?
    public var lastSuccessAt: Date?
    public var problem: SourceProblem?
    public var connectedAt: Date
    /// The account every item belongs to. Only Apple Pay has one.
    public var accountID: Account.ID?
}

/// Why the last attempt failed, kept so the reason survives a relaunch.
public enum SourceProblem: String, Codable, Sendable {
    case offline
    case accessExpired
    case accessMissing
    case busy
    case unexpected
}

struct SourceItem: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "sourceItem"

    var source: PaymentObservation.Source
    var sourceScope: String
    var sourceItemID: String
    var outcome: String
    var parserVersion: String
    var processedAt: Date
}

/// Which of the user's accounts a bank's masked number stands for.
public struct AccountBinding: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "accountBinding"

    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var issuer: Account.Issuer
    public var instrument: AccountHint.Instrument
    public var digits: String
    public var accountID: Account.ID
    public var createdAt: Date

    public var hint: AccountHint { AccountHint(issuer: issuer, instrument: instrument, digits: digits) }
}

/// A parsed payment that can't enter the ledger until its account is known.
public struct HeldObservation: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "heldObservation"

    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var sourceItemID: String
    public var issuer: Account.Issuer
    public var instrument: AccountHint.Instrument
    public var digits: String
    /// Stored as JSON by GRDB. Parsed fields only.
    public var candidate: ObservationCandidate

    init(_ candidate: ObservationCandidate) {
        let hint = candidate.accountHint ?? AccountHint(issuer: .other, instrument: .account, digits: "")
        source = candidate.source
        sourceScope = candidate.sourceScope
        sourceItemID = candidate.sourceItemID
        issuer = hint.issuer
        instrument = hint.instrument
        digits = hint.digits
        self.candidate = candidate
    }

    public var hint: AccountHint { AccountHint(issuer: issuer, instrument: instrument, digits: digits) }
}
