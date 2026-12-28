import Foundation
import GRDB

/// What several witnesses of one purchase have in common when their words or
/// their cards differ.
extension LedgerStore {
    // MARK: - Shop names

    static let confirmedReason = "You confirmed this is the same purchase"

    /// Names the user has said belong to one shop, by joining two records. A bank
    /// may print a company nobody knows where Wallet prints the shop, and that is
    /// only worth asking about once.
    static func knownAliases(_ db: Database) throws -> [Set<String>] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT DISTINCT entryID, merchantText FROM observation
            WHERE merchantText <> '' AND entryID IN (SELECT entryID FROM observation WHERE matchReason = ?)
            """, arguments: [confirmedReason])
        return Dictionary(grouping: rows) { $0["entryID"] as String }.values.compactMap { rows in
            let names = Set(rows.map { MerchantIdentity(name: $0["merchantText"]) }.filter(\.canBeRemembered).map(\.key))
            return names.count > 1 ? names : nil
        }
    }

    static func shopLikeness(
        _ candidate: ObservationCandidate, _ entry: LedgerEntry, _ evidence: [PaymentObservation], _ aliases: [Set<String>]
    ) -> MerchantLikeness {
        let names = [entry.merchantName] + evidence.map(\.merchantText)
        let likeness = MerchantLikeness(candidate.merchantText, names)
        guard !likeness.isSameShop, !aliases.isEmpty else { return likeness }
        let own = MerchantIdentity(name: candidate.merchantText).key, known = Set(names.map { MerchantIdentity(name: $0).key })
        return aliases.contains { $0.contains(own) && !$0.isDisjoint(with: known) } ? .same : likeness
    }

    /// Whether two sources' reports, with these times and names, are of one
    /// purchase. Banks add a company or a city to a name.
    static func isOneMoment(_ first: Date, _ second: Date, _ shop: MerchantLikeness) -> Bool {
        let minutes = abs(first.timeIntervalSince(second)) / 60
        return shop == .same && minutes <= 15 || shop == .extended && minutes <= 5
            || shop == .sameGateway && minutes <= 2
    }

    /// Whether two banks' own clocks, or one bank's twice, put these at different
    /// moments. A tap or a text without a time only says when it arrived.
    static func havePrintedTimesApart(_ first: ObservationCandidate, _ second: ObservationCandidate) -> Bool {
        first.hasPrintedTime && second.hasPrintedTime && abs(first.eventAt.timeIntervalSince(second.eventAt)) > printedTolerance
    }

    static func hasPrintedTimeApart(from evidence: [PaymentObservation], _ candidate: ObservationCandidate) -> Bool {
        candidate.hasPrintedTime && evidence.contains {
            !$0.isFromWallet && $0.isTimed && abs($0.eventAt.timeIntervalSince(candidate.eventAt)) > printedTolerance
        }
    }

    /// One text may leave out the seconds, or print when it was sent.
    private static let printedTolerance: TimeInterval = 2 * 60

    // MARK: - Cards

    /// The same purchase under another card, nearest in time first.
    struct Crossing {
        /// Filed under a card that this report knows better.
        var assumed: [LedgerEntry] = []
        /// Filed under a card that this report can't know.
        var named: [LedgerEntry] = []
        /// What may be it, if the user says so.
        var similar: [LedgerEntry.ID] = []
    }

    /// Daijin files a tap under the card chosen in Settings, but only the bank,
    /// or Wallet showing the number, knows which card paid. Finds, moments apart,
    /// the other half of a purchase that two reports filed under different cards.
    static func crossing(_ candidate: ObservationCandidate, accountID: Account.ID, _ db: Database) throws -> Crossing {
        var crossing = Crossing()
        guard [.wallet, .sms, .email, .notification].contains(candidate.source), candidate.isTimely,
              [.purchase, .refund].contains(candidate.kind) else { return crossing }
        let word = CardWord(candidate), span: TimeInterval = 5 * 60
        let others = try LedgerEntry
            .filter(Column("accountID") != accountID && Column("amountMinor") == candidate.amount.minorUnits)
            .filter(Column("currencyCode") == candidate.amount.currencyCode && Column("kind") == candidate.kind.rawValue)
            .filter(!["failed", "scheduled"].contains(Column("lifecycle")))
            .filter((candidate.eventAt - span...candidate.eventAt + span).contains(Column("occurredAt")))
            .order(Column("occurredAt"), Column("id"))
            .fetchAll(db)
            .sorted { abs($0.occurredAt.timeIntervalSince(candidate.eventAt)) < abs($1.occurredAt.timeIntervalSince(candidate.eventAt)) }
        guard !others.isEmpty else { return crossing }
        let aliases = try knownAliases(db)
        for entry in others {
            let evidence = try evidence(db, for: entry.id), known = CardWord(evidence)
            // Two cards that were both named are two purchases, and so is what
            // this source has reported before.
            guard known != word, evidence.contains(where: \.isTimely), !evidence.contains(where: {
                $0.source == .manual || $0.source == candidate.source && $0.sourceScope == candidate.sourceScope
            }), try !overrides(db, for: entry.id).contains(.account) else { continue }
            let isSameShop = shopLikeness(candidate, entry, evidence, aliases).isSameShop
            if candidate.status == .failed {
                // The tap it declined, or a retry that worked on the other card.
                if isSameShop, known < word, evidence.allSatisfy({ $0.status == .provisional }) { crossing.similar.append(entry.id) }
            } else if !isSameShop {
                crossing.similar.append(entry.id)
            } else if known < word {
                crossing.assumed.append(entry)
            } else {
                crossing.named.append(entry)
            }
        }
        return crossing
    }

    /// Files a purchase under the card that was named for it.
    static func move(_ entry: LedgerEntry, to accountID: Account.ID, now: Date, _ db: Database) throws {
        var entry = entry
        entry.accountID = accountID
        entry.updatedAt = now
        try entry.update(db)
    }
}

/// How well a report knows which card paid.
enum CardWord: Int, Comparable {
    /// The user typed it in, before or after any source noticed it.
    case typed
    /// A tap is filed under the card chosen in Settings.
    case chosen
    /// Wallet's notification went by that choice too, or by the bank it named.
    case shown
    /// The bank, or a number on Wallet's notification.
    case named

    static func < (first: Self, second: Self) -> Bool { first.rawValue < second.rawValue }

    init(_ candidate: ObservationCandidate) { self.init(candidate.source, candidate.parserVersion) }

    init(_ evidence: [PaymentObservation]) {
        self = evidence.map { CardWord($0.source, $0.parserVersion) }.max() ?? .named
    }

    private init(_ source: PaymentObservation.Source, _ parserVersion: String) {
        self = switch source {
        case .manual: .typed
        case .wallet: .chosen
        case .notification where parserVersion == WalletNoticeReader.version: .shown
        case .notification, .sms, .email, .statement: .named
        }
    }
}

extension ObservationCandidate {
    /// Whether a bank wrote down when this was paid.
    var hasPrintedTime: Bool { !isFromWallet && isEventTimeExact }
}
