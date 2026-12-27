import Foundation

/// One report of a payment the user deleted, kept for a while so that another
/// source telling of the same payment doesn't bring it back.
public struct DeletedPayment: Hashable, Codable, Sendable {
    /// Later than this nothing new is heard of a payment. A mailbox is first read
    /// from 30 days back.
    static let memory: TimeInterval = 30 * 86_400

    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var sourceItemID: String
    /// The entry it belonged to. Reports of one payment share it.
    public var entryID: LedgerEntry.ID
    public var accountID: Account.ID
    public var amountMinor: Int64
    public var currencyCode: String
    public var merchantText: String
    public var status: LedgerEntry.Lifecycle
    public var eventAt: Date
    /// Whether a bank wrote down the time, so another time is another payment.
    public var hasPrintedTime: Bool
    public var referenceKind: PaymentObservation.ReferenceKind?
    public var referenceValue: String?
    public var deletedAt: Date

    public var amount: Money { Money(minorUnits: amountMinor, currencyCode: currencyCode) }

    init(_ report: PaymentObservation, of entryID: LedgerEntry.ID, on accountID: Account.ID, deletedAt: Date) {
        source = report.source
        sourceScope = report.sourceScope
        sourceItemID = report.sourceItemID
        self.entryID = entryID
        self.accountID = accountID
        amountMinor = report.amountMinor
        currencyCode = report.currencyCode
        merchantText = report.merchantText
        status = report.status
        eventAt = report.eventAt
        hasPrintedTime = !report.isFromWallet && report.isTimed
        referenceKind = report.referenceKind
        referenceValue = report.referenceValue
        self.deletedAt = deletedAt
    }
}
