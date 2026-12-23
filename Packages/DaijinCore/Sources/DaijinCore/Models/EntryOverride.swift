import Foundation

/// A user decision about one field of an entry. Later evidence, rules and
/// parser upgrades must leave overridden fields alone.
public struct EntryOverride: Hashable, Codable, Sendable {
    public enum Field: String, Codable, Sendable, CaseIterable {
        case category
        case kind
        case lifecycle
        case merchant
        case amount
        case account
        case date
    }

    public var entryID: LedgerEntry.ID
    public var field: Field
    public var createdAt: Date

    public init(entryID: LedgerEntry.ID, field: Field, createdAt: Date) {
        self.entryID = entryID
        self.field = field
        self.createdAt = createdAt
    }
}
