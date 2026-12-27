import Foundation
import GRDB

/// A shop that never asks for a photo: a chemist, a tailor, a parking lot.
/// Kept in the journal because a tap is reported while the ledger is sealed.
public struct QuietShop: Identifiable, Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "quietShop"

    /// `MerchantIdentity.key`.
    public var merchantKey: String
    /// As the user knows it.
    public var name: String
    public var addedAt: Date

    public var id: String { merchantKey }
}

extension JournalStore {
    /// Never again asks for a photo after a payment at this shop. Returns
    /// `false` and keeps nothing for a payment gateway or an empty name, which
    /// stand for many shops.
    @discardableResult
    public func neverAsk(at shop: String, now: Date = .now) async throws -> Bool {
        let merchant = MerchantIdentity(name: shop)
        guard merchant.canBeRemembered else { return false }
        try await writer.write { db in try QuietShop(merchantKey: merchant.key, name: PlainText.line(shop), addedAt: now).save(db) }
        return true
    }

    /// Takes it back.
    public func askAgain(at merchantKey: String) async throws {
        _ = try await writer.write { db in try QuietShop.deleteOne(db, key: merchantKey) }
    }

    /// Whether the shop with this `MerchantIdentity.key` never asks.
    public func isQuiet(_ merchantKey: String) async throws -> Bool {
        try await writer.read { db in try QuietShop.exists(db, key: merchantKey) }
    }

    /// Every one, by name.
    public func quietShops() async throws -> [QuietShop] {
        try await writer.read { db in
            try QuietShop.order(Column("name").collating(.localizedCaseInsensitiveCompare), Column("merchantKey")).fetchAll(db)
        }
    }

    // MARK: - A photo that came first

    /// How far from its photo a table is paid for, in metres.
    static let samePlace: Double = 200

    /// The newest photo a payment at `moment` may already have: taken in the
    /// three hours before it, close to where the tap was or at a place the user
    /// gave for this shop. A photo taken after another payment has one already.
    ///
    /// Needs only the journal, so it can be asked while the iPhone is locked.
    ///
    /// - Parameter merchantKey: `MerchantIdentity.key` of the shop.
    public func recentPhoto(near spot: Coordinate?, shop merchantKey: String?, before moment: Date = .now) async throws -> Visit? {
        let first = moment - JournalKeeper.joinWindow, last = moment + CaptureWindow.samePayment
        return try await writer.read { db in
            let answers = try merchantKey.map { key in try ShopPlace.filter(Column("merchantKey") == key).fetchAll(db).map(\.placeID) } ?? []
            let photographed = try Self.liveVisits(db, where: Column("fileName") != nil && Column("takenAt") >= first && Column("takenAt") <= last)
            guard !photographed.isEmpty else { return nil }
            let paid = Set(try Visit.ID.fetchAll(db, sql: "SELECT visitID FROM captureWindow WHERE visitID IS NOT NULL"))
            return try photographed.first { visit in
                guard !paid.contains(visit.id) else { return false }
                if let placeID = visit.placeID, answers.contains(placeID) { return true }
                guard let spot else { return false }
                let place = try visit.placeID.flatMap { try Place.fetchOne(db, key: $0) }
                return [visit.moment?.coordinate, place?.coordinate].contains { $0.map { $0.distance(to: spot) <= Self.samePlace } ?? false }
            }
        }
    }
}
