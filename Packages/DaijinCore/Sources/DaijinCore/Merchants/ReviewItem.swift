import Foundation

/// One decision waiting for the user.
public enum ReviewItem: Identifiable, Hashable, Sendable {
    /// Purchases from one merchant that have no category.
    case unknownMerchant(UnknownMerchant)
    /// A payment that is either spending or a transfer.
    case unidentifiedPayment(EntryRow)
    /// Two entries that may be the same payment.
    case possibleDuplicate(DuplicatePair)
    /// Alerts in one bank format that Daijin isn't sure it reads correctly, or in
    /// any proven format when the bank's signature is missing.
    case alertsToCheck(AlertGroup)
    /// Payments from a card or account the user hasn't identified.
    case unknownAccount(HeldGroup)
    /// A tap whose amount was missing or unclear.
    case draft(PaymentDraft)
    /// Taps no bank has confirmed after a few days.
    case unmatchedTaps(TapGroup)
    /// The user confirmed this one, and then the bank reported a decline.
    case declined(EntryRow)
    /// A statement row that may be a purchase Daijin already has.
    case statementRow(StatementQuestion)
    /// Money that left the bank and may have paid the card.
    case possibleTransfer(TransferPair)
    /// A card bill read from an email.
    case cardBill(BillProposal)
    /// The bank printed a limit the user hasn't agreed to.
    case cardLimit(LimitProposal)

    public struct TransferPair: Hashable, Sendable {
        public var link: EntryLink
        public var bank: EntryRow
        public var card: EntryRow
    }

    public struct TapGroup: Hashable, Sendable {
        /// Newest first.
        public var rows: [EntryRow]
        public var atStake: Money
    }

    public struct AlertGroup: Hashable, Sendable {
        /// The parser version every alert here was read with, or a name for all
        /// proven bank emails.
        public var parserVersion: String
        /// Newest first.
        public var rows: [EntryRow]
        public var atStake: Money
    }

    public struct HeldGroup: Hashable, Sendable {
        public var hint: AccountHint
        public var source: PaymentObservation.Source
        public var sourceScope: String
        /// Newest first.
        public var payments: [ObservationCandidate]
        public var atStake: Money
        /// Daijin made an account for it, and the user took that back. Only they
        /// can make one now.
        public var wasTakenBack = false
    }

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
        case .alertsToCheck(let group): "alerts:\(group.parserVersion):\(group.atStake.currencyCode)"
        case .unknownAccount(let group):
            "account:\(group.sourceScope):\(group.hint.issuer.rawValue):\(group.hint.instrument.rawValue):\(group.hint.digits)"
        case .draft(let draft): "draft:\(draft.id)"
        case .unmatchedTaps: "taps"
        case .declined(let row): "declined:\(row.id.rawValue)"
        case .statementRow(let question): "statement:\(question.id)"
        case .possibleTransfer(let pair): "transfer:\(pair.link.id.rawValue)"
        case .cardBill(let proposal): "bill:\(proposal.bill.id.rawValue)"
        case .cardLimit(let proposal): "limit:\(proposal.account.id.rawValue):\(proposal.amount.minorUnits)"
        }
    }

    /// Nobody knows how much is at stake.
    public var isMissingAmount: Bool { if case .draft = self { true } else { false } }

    /// The number to show beside it.
    public var figure: Money {
        switch self {
        case .cardBill(let proposal): proposal.bill.total
        case .cardLimit(let proposal): proposal.amount
        default: atStake
        }
    }

    /// Rupees affected by the decision. Always positive.
    public var atStake: Money {
        switch self {
        case .unknownMerchant(let group): group.atStake
        case .unidentifiedPayment(let row): row.entry.amount.magnitude
        case .possibleDuplicate(let pair): pair.other.entry.amount.magnitude
        case .alertsToCheck(let group): group.atStake
        case .unknownAccount(let group): group.atStake
        case .draft: .zero
        case .unmatchedTaps(let group): group.atStake
        case .declined(let row): row.entry.amount.magnitude
        case .statementRow(let question): question.candidate.amount.magnitude
        case .possibleTransfer(let pair): pair.bank.entry.amount.magnitude
        // Neither changes what was spent.
        case .cardBill, .cardLimit: .zero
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
