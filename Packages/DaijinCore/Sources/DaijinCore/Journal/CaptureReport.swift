import Foundation
import GRDB

/// What a tap or a bank's message says about a payment, as far as asking for
/// its photo needs to know. No amount, no card, nothing of the text.
public struct CaptureReport: Hashable, Sendable {
    /// The tap's or the message's own identifier, as its evidence carries it.
    public var sourceItemID: String
    public var paidAt: Date
    /// `false` for a day, and for a message stamped with the time it arrived.
    /// Such a payment can't be said to be half an hour old.
    public var isTimeExact: Bool
    /// `MerchantIdentity.key` of the shop. Empty when none was named.
    public var merchantKey: String
    /// The shop is known to sell something other than a meal out: a pharmacy,
    /// a petrol pump, a delivery app. Nobody is asked for a photo there.
    public var isElsewhere: Bool

    public init(sourceItemID: String, paidAt: Date, isTimeExact: Bool = true, merchantName: String) {
        let shop = MerchantIdentity(name: merchantName)
        self.sourceItemID = sourceItemID
        self.paidAt = paidAt
        self.isTimeExact = isTimeExact
        merchantKey = shop.key
        isElsewhere = shop.isGateway || (shop.knownCategoryID.map { $0 != SpendingCategory.cafes } ?? false)
    }

    /// Whether the payment was made just now, by the bank's own clock. One whose
    /// time isn't known never is.
    public func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(paidAt)
        return isTimeExact && age < CaptureWindow.length && age > -300
    }

    /// The window this report opens.
    ///
    /// - Parameters:
    ///   - coordinate: Where Shortcuts said the tap was, if it handed that over.
    ///   - accuracy: Metres it may be off by. Left out when not above zero.
    public func window(coordinate: Coordinate? = nil, accuracy: Double? = nil) -> CaptureWindow {
        CaptureWindow(
            sourceItemID: sourceItemID, openedAt: paidAt, coordinate: coordinate,
            accuracy: accuracy.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, merchantKey: merchantKey.isEmpty ? nil : merchantKey
        )
    }
}

extension WalletTap {
    /// A tap is made at a till, at the time it reports.
    public var captureReport: CaptureReport {
        CaptureReport(sourceItemID: id, paidAt: eventAt, merchantName: merchantText)
    }
}

extension BankDelivery {
    /// See `ObservationCandidate.captureReport`. An unread message asks for nothing.
    public var captureReport: CaptureReport? { payment?.captureReport }
}

extension ObservationCandidate {
    /// `nil` unless it reports money spent at a shop: a bill, a refund, a
    /// transfer or a declined card asks for nothing.
    public var captureReport: CaptureReport? {
        guard kind == .purchase, amount.minorUnits < 0, status != .failed, status != .scheduled else { return nil }
        return CaptureReport(sourceItemID: sourceItemID, paidAt: eventAt, isTimeExact: isEventTimeExact, merchantName: merchantText)
    }
}

extension JournalStore {
    /// Says where the tap behind a window was, when that is learned a moment
    /// after the window opened. A window that already knows keeps what it has.
    /// Returns whether anything changed.
    @discardableResult
    public func noteWhere(_ coordinate: Coordinate, accuracy: Double?, forWindow sourceItemID: String) async throws -> Bool {
        let fix = PlaceMatcher.Fix(coordinate: coordinate, accuracy: accuracy ?? 65)
        guard fix.isUsable else { return false }
        return try await writer.write { db in
            try db.execute(
                sql: "UPDATE captureWindow SET latitude = ?, longitude = ?, accuracy = ? WHERE sourceItemID = ? AND latitude IS NULL",
                arguments: [coordinate.latitude, coordinate.longitude, accuracy.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, sourceItemID]
            )
            return db.changesCount > 0
        }
    }

    /// Whether the user has ever said which place this shop is.
    public func isShopRemembered(_ merchantKey: String) async throws -> Bool {
        guard !merchantKey.isEmpty else { return false }
        return try await !rememberedShops().places(for: merchantKey).isEmpty
    }
}
