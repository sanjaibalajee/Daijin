import Foundation
import GRDB

/// One statement the user imported, without the file.
public struct StatementImport: Identifiable, Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "statementImport"

    public let id: String
    public var accountID: Account.ID
    public var fingerprint: String
    public var layout: StatementLayout
    public var periodStart: Date?
    public var periodEnd: Date?
    public var rowCount: Int
    public var openingMinor: Int64?
    public var closingMinor: Int64?
    /// What was wrong with the file itself. The ledger's side is worked out anew
    /// each time it is shown.
    public var problems: [StatementProblem]
    public var importedAt: Date

    public var period: ClosedRange<Date>? {
        guard let periodStart, let periodEnd, periodStart <= periodEnd else { return nil }
        return periodStart...periodEnd
    }
}

/// One row of an import and what became of it.
struct StatementRowRecord: Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "statementRow"

    enum Outcome: String, Codable, Sendable {
        /// Evidence for an entry. If the entry is gone, the user deleted it.
        case placed
        case question
        /// An overlapping statement brought this row already.
        case covered
    }

    var importID: String
    var ordinal: Int
    var day: Date
    var amountMinor: Int64
    var signature: String
    var outcome: Outcome
    var coveredByImportID: String?
    var coveredByOrdinal: Int?
    var suggestedEntryID: LedgerEntry.ID?
    var replacedKind: LedgerEntry.Kind?
    var candidate: ObservationCandidate

    init(importID: String, ordinal: Int, candidate: ObservationCandidate) {
        self.importID = importID
        self.ordinal = ordinal
        day = BankDate.calendar.startOfDay(for: candidate.eventAt)
        amountMinor = candidate.amount.minorUnits
        signature = Self.signature(shop: candidate.merchantText, reference: candidate.referenceValue)
        outcome = .placed
        self.candidate = candidate
        self.candidate.sourceScope = importID
        self.candidate.sourceItemID = String(ordinal)
    }

    static func signature(shop: String, reference: String?) -> String {
        MerchantIdentity(name: shop).key + "|" + (reference ?? "")
    }

    var key: [String: any DatabaseValueConvertible] { ["importID": importID, "ordinal": ordinal] }
}

/// A row Daijin won't place without the user. It counts nowhere until then.
public struct StatementQuestion: Hashable, Sendable, Identifiable {
    var importID: String
    var ordinal: Int
    public var candidate: ObservationCandidate
    public var accountID: Account.ID
    /// The purchase it may be. Gone if the user deleted it meanwhile.
    public var match: EntryRow?

    public var id: String { "\(importID):\(ordinal)" }
    /// The same purchase at another amount, such as a hold that settled.
    public var isOtherAmount: Bool { match.map { $0.entry.amount != candidate.amount } ?? false }
}

/// What importing would do, worked out without doing it.
public struct StatementPlan: Hashable, Sendable {
    public var matched = 0
    public var added = 0
    /// Already here from another statement.
    public var covered = 0
    public var toAsk = 0
    /// The account was saved with other digits than the statement prints.
    public var hasOtherDigits = false
}

/// A statement with everything that keeps it from being verified today.
public struct StatementReport: Hashable, Sendable, Identifiable {
    public var statement: StatementImport
    public var problems: [StatementProblem]
    /// Payments of this account the statement doesn't list.
    public var unlisted: [EntryRow] = []
    /// Rows whose payment the user deleted, moved or folded into another.
    public var missing: [ObservationCandidate] = []

    public var id: String { statement.id }
    public var isVerified: Bool { problems.isEmpty }
}
