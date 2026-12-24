import Foundation

/// One piece of evidence for a ledger entry. Holds parsed fields only: there is
/// deliberately no place to put a raw message, email body or statement row.
/// (The build plan's "Observation"; the longer name avoids Apple's module.)
public struct PaymentObservation: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<PaymentObservation>

    /// Who reported the payment.
    public enum Source: String, Codable, Sendable, CaseIterable {
        case wallet
        case sms
        case email
        /// Shown on this iPhone by Wallet or a bank's app.
        case notification
        case statement
        case manual
    }

    /// How the report reached Daijin. An SMS delivered by a Shortcut is still an SMS.
    public enum Transport: String, Codable, Sendable {
        case inApp
        case shortcut
        case gmail
        case localMail
        case paste
        case file
    }

    /// Issuer references are only comparable with references of the same kind.
    public enum ReferenceKind: String, Codable, Sendable {
        case upi
        case cardAuthorization
        case acquirerReference
        case bankReference
    }

    public let id: ID
    public var entryID: LedgerEntry.ID
    public var source: Source
    public var transport: Transport
    /// The mailbox, device or file the item came from.
    public var sourceScope: String
    /// Unique within `source` and `sourceScope`. Seeing it twice is a replay.
    public var sourceItemID: String
    public var referenceKind: ReferenceKind?
    public var referenceValue: String?
    public var amountMinor: Int64
    public var currencyCode: String
    public var merchantText: String
    public var status: LedgerEntry.Lifecycle
    public var eventAt: Date
    public var receivedAt: Date
    public var parserVersion: String
    /// Plain-language reason this evidence was attached to its entry.
    public var matchReason: String?
    /// Daijin is not sure it read or matched this correctly. Until the user
    /// agrees it can never confirm a payment, and its entry waits in Review.
    public var needsCheck: Bool

    public var amount: Money { Money(minorUnits: amountMinor, currencyCode: currencyCode) }

    /// What this evidence proves today, which is less than it claims while unchecked.
    var effectiveStatus: LedgerEntry.Lifecycle {
        needsCheck && status.certainty > LedgerEntry.Lifecycle.failed.certainty ? .provisional : status
    }

    public init(
        id: ID = .make(),
        entryID: LedgerEntry.ID,
        source: Source,
        transport: Transport,
        sourceScope: String,
        sourceItemID: String,
        reference: (kind: ReferenceKind, value: String)? = nil,
        amount: Money,
        merchantText: String,
        status: LedgerEntry.Lifecycle,
        eventAt: Date,
        receivedAt: Date,
        parserVersion: String,
        matchReason: String? = nil,
        needsCheck: Bool = false
    ) {
        self.id = id
        self.entryID = entryID
        self.source = source
        self.transport = transport
        self.sourceScope = sourceScope
        self.sourceItemID = sourceItemID
        self.referenceKind = reference?.kind
        self.referenceValue = reference?.value
        self.amountMinor = amount.minorUnits
        self.currencyCode = amount.currencyCode
        self.merchantText = merchantText
        self.status = status
        self.eventAt = eventAt
        self.receivedAt = receivedAt
        self.parserVersion = parserVersion
        self.matchReason = matchReason
        self.needsCheck = needsCheck
    }
}
