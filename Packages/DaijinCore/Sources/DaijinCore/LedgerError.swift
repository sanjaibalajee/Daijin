import Foundation

public enum LedgerError: Error, Equatable, Sendable {
    case amountMustBePositive
    case amountTooLarge
    case unsupportedCurrency
    case entryNotFound
    case accountNotFound
    case accountInUse
    /// A statement was imported into this account.
    case accountHasStatements
    /// Apple Pay taps go to this account.
    case accountHasSource
    case accountNameMissing
    case invalidLastFour
    case transferNeedsTwoAccounts
    case repaymentNeedsCard
    case minimumAboveBill
    case unsupportedEdit
    case merchantCannotBeRemembered
    case changedSinceUndo
    case wrongLedgerKind
    /// The mailbox was stopped or disconnected while work was under way.
    case sourceSessionEnded
    case anotherSourceConnected
}

extension LedgerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .amountMustBePositive: "Enter an amount above zero."
        case .amountTooLarge: "That amount looks too large. Check the digits and try again."
        case .unsupportedCurrency: "Entries are recorded in rupees for now."
        case .entryNotFound: "This entry is no longer in the ledger."
        case .accountNotFound: "That account is no longer available. Choose another one."
        case .accountInUse: "This account has entries, so it can be archived but not deleted."
        case .accountHasStatements: "This account has imported statements. Remove them first."
        case .accountHasSource: "Apple Pay taps go to this account. Choose another card or turn Apple Pay off first."
        case .accountNameMissing: "Give the account a name."
        case .invalidLastFour: "Enter exactly four digits, or leave it empty."
        case .transferNeedsTwoAccounts: "Choose two different accounts for a transfer."
        case .repaymentNeedsCard: "Choose the credit card this payment was for."
        case .minimumAboveBill: "The minimum can’t be more than the bill."
        case .unsupportedEdit: "This kind of entry can’t be changed that way. Delete it and add it again."
        case .merchantCannotBeRemembered: "This name is shared by many shops, so it can’t be remembered as one merchant."
        case .changedSinceUndo: "This entry changed afterwards, so the earlier step can’t be undone."
        case .sourceSessionEnded: "Importing was stopped, so nothing more was added."
        case .anotherSourceConnected: "Another mailbox is already connected. Disconnect it first."
        case .wrongLedgerKind: "This file belongs to a different ledger, so nothing was changed."
        }
    }
}
