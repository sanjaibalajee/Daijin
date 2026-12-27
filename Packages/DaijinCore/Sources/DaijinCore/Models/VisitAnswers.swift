import Foundation

/// A payment the user said was no visit.
public struct NotVisit: Hashable, Codable, Sendable {
    public var entryID: LedgerEntry.ID
    public var createdAt: Date
}

/// A shop whose payments are never visits, such as an office canteen.
public struct ShopWithoutVisits: Identifiable, Hashable, Codable, Sendable {
    public var merchantKey: String
    public var merchantName: String
    public var createdAt: Date

    public var id: String { merchantKey }
}
