import Foundation
import GRDB

/// The half hour after a payment in which Daijin asks for the photo.
///
/// Opened by the Apple Pay automation or a bank's message, possibly while the
/// iPhone is locked and the ledger sealed. So it is keyed on the tap's or the
/// message's own identifier and knows nothing of an entry or an amount. It
/// never leaves this iPhone.
public struct CaptureWindow: Identifiable, Hashable, Codable, Sendable {
    public static let length: TimeInterval = 30 * 60

    /// The tap's or the message's item identifier, as its evidence carries it.
    public var sourceItemID: String
    /// When the payment was made.
    public var openedAt: Date
    /// Where Shortcuts said the tap was, if it handed that over.
    public var coordinate: Coordinate?
    public var accuracy: Double?
    /// `MerchantIdentity.key` of the shop, for finding the place.
    public var merchantKey: String?
    /// The visit whose photo was taken in this window.
    public var visitID: Visit.ID?
    /// The user sent it away.
    public var closedAt: Date?
    /// The visit has been tied to the payment in the ledger.
    public var linkedAt: Date?

    public var id: String { sourceItemID }
    public var closesAt: Date { openedAt + Self.length }

    public init(
        sourceItemID: String, openedAt: Date, coordinate: Coordinate? = nil, accuracy: Double? = nil, merchantKey: String? = nil
    ) {
        self.sourceItemID = sourceItemID
        self.openedAt = openedAt
        self.coordinate = coordinate
        self.accuracy = accuracy
        self.merchantKey = merchantKey
    }

    /// Still waiting for its photo.
    public func isOpen(at moment: Date) -> Bool {
        visitID == nil && closedAt == nil && moment < closesAt
    }

    /// Seconds left for the photo. Zero once used, sent away or run out.
    public func remaining(at moment: Date) -> TimeInterval {
        isOpen(at: moment) ? min(Self.length, closesAt.timeIntervalSince(moment)) : 0
    }

    /// Where the tap was, for `PlaceMatcher`.
    public var fix: PlaceMatcher.Fix? {
        coordinate.map { PlaceMatcher.Fix(coordinate: $0, accuracy: accuracy ?? 65) }
    }
}

extension CaptureWindow: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "captureWindow"

    public init(row: Row) throws {
        sourceItemID = row["sourceItemID"]
        openedAt = row["openedAt"]
        let latitude: Double? = row["latitude"], longitude: Double? = row["longitude"]
        coordinate = latitude.flatMap { latitude in longitude.map { Coordinate(latitude: latitude, longitude: $0) } }
        accuracy = row["accuracy"]
        merchantKey = row["merchantKey"]
        visitID = row["visitID"]
        closedAt = row["closedAt"]
        linkedAt = row["linkedAt"]
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["sourceItemID"] = sourceItemID
        container["openedAt"] = openedAt
        container["latitude"] = coordinate?.latitude
        container["longitude"] = coordinate?.longitude
        container["accuracy"] = accuracy
        container["merchantKey"] = merchantKey
        container["visitID"] = visitID
        container["closedAt"] = closedAt
        container["linkedAt"] = linkedAt
    }
}
