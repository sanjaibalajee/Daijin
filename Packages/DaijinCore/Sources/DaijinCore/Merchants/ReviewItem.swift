import Foundation

/// One decision waiting for the user.
public enum ReviewItem: Identifiable, Hashable, Sendable {
    /// Purchases from one merchant that have no category.
    case unknownMerchant(UnknownMerchant)
    /// A payment that is either spending or a transfer.
    case unidentifiedPayment(EntryRow)
    /// Two entries that may be the same payment.
    case possibleDuplicate(DuplicatePair)

    public struct UnknownMerchant: Hashable, Sendable {
        public var merchantKey: String
        public var name: String
        /// Largest amount first.
        public var rows: [EntryRow]
        public var suggestedCategoryID: SpendingCategory.ID?
        public var canBeRemembered: Bool
        public var atStake: Money
    }

    public struct DuplicatePair: Hashable, Sendable {
        public var link: EntryLink
        /// The more certain entry, which survives a merge.
        public var kept: EntryRow
        public var other: EntryRow
    }

    public var id: String {
        switch self {
        case .unknownMerchant(let group):
            group.merchantKey.isEmpty
                ? "entry:\(group.rows[0].id.rawValue)"
                : "merchant:\(group.merchantKey):\(group.atStake.currencyCode)"
        case .unidentifiedPayment(let row): "payment:\(row.id.rawValue)"
        case .possibleDuplicate(let pair): "duplicate:\(pair.link.id.rawValue)"
        }
    }

    /// Rupees affected by the decision. Always positive.
    public var atStake: Money {
        switch self {
        case .unknownMerchant(let group): group.atStake
        case .unidentifiedPayment(let row): row.entry.amount.magnitude
        case .possibleDuplicate(let pair): pair.other.entry.amount.magnitude
        }
    }
}

/// Which entries a category decision reaches.
public enum CategoryScope: Hashable, Sendable {
    case justThisOne
    case rememberForMerchant
}

/// What "Remember for this merchant" would do, before it is done.
public struct MerchantRulePreview: Equatable, Sendable {
    /// Entries whose category would change, including the one being reviewed.
    public var affected: [EntryRow]
    /// Entries left alone because the user already chose their category.
    public var keptChoices: Int
}
