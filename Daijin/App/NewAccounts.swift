import DaijinCore
import Foundation
import UIKit

/// Cards and accounts that make themselves: a bank's message names one Daijin has
/// never seen, and nothing the user has could be it. Only a real doubt is asked about,
/// in Review.
enum NewAccount: Equatable {
    /// One of the user's own.
    case known(Account.ID)
    /// None of them. This is what it would be.
    case new(Account)
    /// It could be one of them, or nothing says whose it is.
    case unclear

    init(_ hint: AccountHint, among accounts: [Account]) {
        guard hint.issuer != .other else { self = .unclear; return }
        let kind: Account.Kind = hint.instrument == .card ? .creditCard : .bank
        // One that was put away and could be it. Making it again would double it.
        let isArchived = accounts.contains {
            $0.isArchived && $0.kind == kind && $0.issuer == hint.issuer
                && (hint.instrument == .debitCard || hint.digits.count < 4 || $0.lastFour == nil || $0.lastFour == hint.digits)
        }
        let same = accounts.filter { !$0.isArchived && $0.kind == kind && ($0.issuer == hint.issuer || $0.issuer == nil || $0.issuer == .other) }
        if hint.instrument != .debitCard, !hint.digits.isEmpty,
           let own = same.first(where: { $0.issuer == hint.issuer && $0.lastFour == hint.digits }) {
            self = .known(own.id)
        } else if hint.instrument == .debitCard, same.count == 1, same[0].issuer == hint.issuer {
            // A debit card draws on the account there, whatever its own number is.
            self = .known(same[0].id)
        } else if isArchived || same.contains(where: { $0.issuer != hint.issuer || $0.lastFour == nil || hint.instrument == .debitCard || hint.digits.count < 4 }) {
            // Some banks print two digits, and some accounts were typed without any.
            self = .unclear
        } else {
            self = .new(.named(by: hint))
        }
    }
}

extension AppModel {
    /// Files payments that wait for a card nobody has to be asked about. Called
    /// whenever the ledger was read, whichever source they came from. Not while
    /// Daijin is closed: whoever is there next sees what was added, and can undo it.
    func nameNewAccounts() {
        guard ledger == .personal, !Self.isNamingAccounts, UIApplication.shared.applicationState != .background else { return }
        let held = reviewItems.compactMap { if case .unknownAccount(let group) = $0 { group } else { nil } }
        var known = accounts, added: [Account] = [], filed: [AccountFiling] = []
        // Accounts before the debit cards that draw on them.
        for group in held.filter({ $0.hint.instrument != .debitCard }) + held.filter({ $0.hint.instrument == .debitCard }) {
            switch NewAccount(group.hint, among: known) {
            case .unclear: continue
            case .known(let id): filed.append(AccountFiling(hint: group.hint, source: group.source, sourceScope: group.sourceScope, accountID: id))
            // It was made once and taken back, so Review asks.
            case .new where group.wasTakenBack: continue
            case .new(let account):
                known.append(account)
                added.append(account)
                filed.append(AccountFiling(hint: group.hint, source: group.source, sourceScope: group.sourceScope, accountID: account.id))
            }
        }
        guard !filed.isEmpty else { return }
        Self.isNamingAccounts = true
        Task { [added, filed] in
            // The first reading comes a moment before the app is ready.
            for _ in 0..<200 where phase != .ready { try? await Task.sleep(for: .milliseconds(50)) }
            // The sample may have been opened meanwhile, and these aren't its own.
            if ledger == .personal {
                // The very first payment may be what turns Money on.
                await settleMoney()
                let message = added.isEmpty || !isMoneyOn ? nil : added.count == 1 ? "Added \(added[0].fullName)" : "Added \(added.count) cards and accounts"
                await perform(message, waitsToBeSeen: true) { store in
                    let new = Set(added.map(\.id))
                    for item in filed where !new.contains(item.accountID) {
                        try await store.bind(item.hint, in: item.sourceScope, of: item.source, to: item.accountID)
                    }
                    guard !added.isEmpty else { return nil }
                    return try await store.makeAccounts(added, filing: filed.filter { new.contains($0.accountID) })
                }
            }
            Self.isNamingAccounts = false
        }
    }

    /// One at a time: each reading of the ledger would start another.
    private static var isNamingAccounts = false
}
