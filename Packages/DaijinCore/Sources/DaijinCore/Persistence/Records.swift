import Foundation
import GRDB

extension RecordID: DatabaseValueConvertible {}

extension Account: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "account"
}

extension SpendingCategory: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "category"
}

extension LedgerEntry: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "ledgerEntry"
}

extension PaymentObservation: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "observation"
}

extension EntryLink: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "entryLink"
}

extension EntryOverride: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "entryOverride"
}

extension MerchantRule: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "merchantRule"
}

extension PayeeRule: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "payeeRule"
}

extension DeletedPayment: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "deletedPayment"
}

extension NotVisit: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "notVisit"
}

extension ShopWithoutVisits: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "shopWithoutVisits"
}

/// The single row that says which ledger a file is.
struct LedgerInfo: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "ledgerInfo"

    var id = 1
    var kind: LedgerKind
    /// The demo runs on a fixed clock so its totals never drift.
    var referenceDate: Date?
    var weeklyLimitMinor: Int64?
    var createdAt: Date
}

public enum LedgerKind: String, Codable, Sendable {
    case personal
    case demo
}
