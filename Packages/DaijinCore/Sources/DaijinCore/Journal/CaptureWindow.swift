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

    /// Where the tap was, for `PlaceMatcher`. `nil` when Shortcuts handed over
    /// a location it couldn't vouch for.
    public var fix: PlaceMatcher.Fix? {
        coordinate.map { PlaceMatcher.Fix(coordinate: $0, accuracy: accuracy ?? 65) }.flatMap { $0.isUsable ? $0 : nil }
    }

    /// Whether another report so close in time is about the same payment: the
    /// same shop, or no shop named by one of them. Two shops that are plainly
    /// different are two payments.
    func isSamePayment(as other: CaptureWindow) -> Bool {
        guard abs(openedAt.timeIntervalSince(other.openedAt)) <= Self.samePayment else { return false }
        guard let mine = merchantKey, let theirs = other.merchantKey, !mine.isEmpty, !theirs.isEmpty else { return true }
        return Self.isSameShop(mine, theirs)
    }

    /// Two reports this close together may be one payment: the tap and the
    /// bank's message about it, or a declined card and the one that worked.
    static let samePayment: TimeInterval = 3 * 60

    /// A bank cuts a name short or adds the city to it. It is still the shop.
    static func isSameShop(_ key: String, _ other: String) -> Bool {
        if key == other || MerchantLikeness(key, [other]).isSameShop { return true }
        let mine = key.split(separator: " ").map(String.init), theirs = other.split(separator: " ").map(String.init)
        return max(PlaceMatcher.likeness(mine, theirs), PlaceMatcher.likeness(theirs, mine)) >= PlaceMatcher.strongName
    }
}

/// What opening a capture window came to.
public struct WindowOpening: Hashable, Sendable {
    /// The window that stands for the payment: the one just opened, or the one
    /// an earlier report of the same payment opened.
    public var window: CaptureWindow
    /// `true` only the first time a payment is reported, and only while its
    /// half hour is running. Ask for the photo then, and never otherwise.
    public var shouldPrompt: Bool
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
