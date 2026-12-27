import Foundation
import GRDB

extension LedgerStore: ObservationMatching {
    /// Turns one candidate into a new entry, evidence for an existing entry, a
    /// question for Review, or nothing when it was seen before.
    @discardableResult
    public func ingest(_ candidate: ObservationCandidate) async throws -> IngestOutcome {
        try await ingest(candidate, now: .now)
    }

    @discardableResult
    func ingest(_ candidate: ObservationCandidate, now: Date) async throws -> IngestOutcome {
        try await writer.write { db in try self.ingest(candidate, now: now, db) }
    }

    func ingest(_ candidate: ObservationCandidate, now: Date, _ db: Database) throws -> IngestOutcome {
        // The demo is a fixed story. Nothing real may enter it.
        guard kind == .personal else { throw LedgerError.wrongLedgerKind }
        guard try !Self.isKnown(candidate, db) else {
            try Self.keepFigures(of: candidate, db)
            return .replay
        }

        guard let accountID = try Self.resolveAccount(for: candidate, db) else {
            try HeldObservation(candidate).insert(db)
            try Self.remember(candidate, outcome: "held", now: now, db)
            return .needsAccount
        }
        try Self.keepBinding(of: candidate, to: accountID, now: now, db)
        let outcome = try Self.file(candidate, under: accountID, now: now, db)
        try Self.remember(candidate, outcome: outcome.code, now: now, db)
        return outcome
    }

    /// Settles a payment whose account is known, with what came along with it.
    static func file(_ candidate: ObservationCandidate, under accountID: Account.ID, now: Date, _ db: Database) throws -> IngestOutcome {
        let outcome = try settle(candidate, accountID: accountID, mayBeDeleted: true, now: now, db)
        try keepFigures(of: candidate, db)
        // The bank's side of a card payment and the card's find each other in either
        // order.
        if [.cardRepayment, .unresolved].contains(candidate.kind), let id = outcome.entryID, let entry = try LedgerEntry.fetchOne(db, key: id) {
            try linkMovements(around: entry, now: now, db)
        }
        return outcome
    }

    // MARK: - Replays

    static func isKnown(_ candidate: ObservationCandidate, _ db: Database) throws -> Bool {
        let key: StatementArguments = [candidate.source.rawValue, candidate.sourceScope, candidate.sourceItemID]
        // `sourceItem` outlives a deleted entry, so its own report never brings it
        // back. What was no payment to an earlier version may be one now.
        let retried = IgnoredReason.worthRetrying.map { "'\($0)'" }.joined(separator: ", ")
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM observation WHERE source = ? AND sourceScope = ? AND sourceItemID = ?)
                OR EXISTS (
                    SELECT 1 FROM sourceItem
                    WHERE source = ? AND sourceScope = ? AND sourceItemID = ? AND outcome NOT IN (\(retried))
                )
            """, arguments: key + key) ?? false
    }

    static func remember(_ candidate: ObservationCandidate, outcome: String, now: Date, _ db: Database) throws {
        try SourceItem(
            source: candidate.source,
            sourceScope: candidate.sourceScope,
            sourceItemID: candidate.sourceItemID,
            outcome: outcome,
            parserVersion: candidate.parserVersion,
            processedAt: now
        ).save(db)
    }

    // MARK: - Account

    /// The user's own answer first. Without one, only a single account with the
    /// same bank, type and four digits will do: digits alone never pick a card.
    static func resolveAccount(for candidate: ObservationCandidate, _ db: Database) throws -> Account.ID? {
        if let id = candidate.accountID { return try Account.exists(db, key: id) ? id : nil }
        guard let hint = candidate.accountHint else { return nil }

        return try applePayAccount(for: candidate, hint, db)
            ?? boundAccount(for: hint, in: candidate.sourceScope, of: candidate.source, db) ?? accountNamed(by: hint, db)
    }

    /// A Wallet notification that names no number is about the card the user
    /// last chose for Apple Pay, unless it names another bank.
    private static func applePayAccount(for candidate: ObservationCandidate, _ hint: AccountHint, _ db: Database) throws -> Account.ID? {
        guard candidate.isFromWallet, candidate.source == .notification, hint.digits.isEmpty,
              let id = try SourceConnection.fetchOne(db, key: SourceChannel.wallet.rawValue)?.accountID,
              let account = try Account.fetchOne(db, key: id), !account.isArchived else { return nil }
        return hint.issuer == .other || hint.issuer == account.issuer ? id : nil
    }

    /// The user's answer for this source, or the one answer they gave everywhere
    /// else for the same bank, type and four digits.
    static func boundAccount(
        for hint: AccountHint, in scope: String, of source: PaymentObservation.Source, _ db: Database
    ) throws -> Account.ID? {
        let answers = try AccountBinding
            .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == hint.instrument.rawValue)
            .filter(Column("digits") == hint.digits)
            .fetchAll(db)
        if let own = answers.first(where: { $0.source == source && $0.sourceScope == scope }) { return own.accountID }
        let others = Set(answers.filter { sharesAnswers(hint, in: scope, of: source, with: $0.sourceScope, of: $0.source) }.map(\.accountID))
        return others.count == 1 ? others.first : nil
    }

    /// Whether what the user said about a number in one place holds in another.
    /// A second mailbox may be someone else's. This iPhone's messages are not.
    static func sharesAnswers(
        _ hint: AccountHint, in scope: String, of source: PaymentObservation.Source,
        with otherScope: String, of otherSource: PaymentObservation.Source
    ) -> Bool {
        let ours = [messageScope, mailScope, pasteScope, walletNoticeScope, bankNoticeScope]
        return hint.namesOneNumber && (source != otherSource || ours.contains(scope) || ours.contains(otherScope))
    }

    /// Gives a source its own copy of an answer it borrowed, so turning the other
    /// source off changes nothing here.
    static func keepBinding(of candidate: ObservationCandidate, to accountID: Account.ID, now: Date, _ db: Database) throws {
        guard candidate.accountID == nil, let hint = candidate.accountHint,
              try boundAccount(for: hint, in: candidate.sourceScope, of: candidate.source, db) == accountID else { return }
        let key: [String: any DatabaseValueConvertible] = [
            "source": candidate.source.rawValue, "sourceScope": candidate.sourceScope, "issuer": hint.issuer.rawValue,
            "instrument": hint.instrument.rawValue, "digits": hint.digits,
        ]
        guard try !AccountBinding.exists(db, key: key) else { return }
        try AccountBinding(
            source: candidate.source, sourceScope: candidate.sourceScope, issuer: hint.issuer, instrument: hint.instrument,
            digits: hint.digits, accountID: accountID, createdAt: now
        ).insert(db)
    }

    static func accountNamed(by hint: AccountHint, _ db: Database) throws -> Account.ID? {
        // A debit card's digits say nothing about the account behind it.
        guard hint.namesOneNumber, hint.instrument != .debitCard else { return nil }
        let kind: Account.Kind = hint.instrument == .card ? .creditCard : .bank
        let matches = try Account
            .filter(Column("issuer") == hint.issuer.rawValue && Column("lastFour") == hint.digits)
            .filter(Column("kind") == kind.rawValue && Column("isArchived") == false)
            .fetchAll(db)
        return matches.count == 1 ? matches[0].id : nil
    }

    // MARK: - Matching

    /// - Parameter mayBeDeleted: Another source may be telling of a payment the
    ///   user has deleted, which then stays deleted.
    static func settle(
        _ candidate: ObservationCandidate,
        accountID: Account.ID,
        isAccountCertain: Bool = false,
        mayBeDeleted: Bool = false,
        now: Date,
        _ db: Database
    ) throws -> IngestOutcome {
        var found = try matchByReference(candidate, accountID: accountID, db)
        let crossing = isAccountCertain ? Crossing() : try crossing(candidate, accountID: accountID, db)
        /// A tap for this purchase that was filed under another card.
        var stray: LedgerEntry?
        /// What else on this card may be the same purchase.
        var similar: [LedgerEntry.ID] = []
        if found == nil {
            let own = try matchBySimilarity(candidate, accountID: accountID, db)
            let certain: LedgerEntry.ID? = if case .same(let id, _) = own { id } else { (crossing.assumed.first ?? crossing.named.first)?.id }
            if mayBeDeleted, let deletion = try deletion(toldOfBy: candidate, accountID: accountID, db),
               try isNearer(deletion, than: certain, to: candidate, db) {
                // From now on this source has spoken of it too.
                try DeletedPayment(
                    candidate.observation(for: deletion.entryID, reason: ""), of: deletion.entryID, on: accountID, deletedAt: deletion.deletedAt
                ).save(db)
                return .replay
            }
            found = own
            if own.isCertain {
                stray = crossing.assumed.first
            } else if let other = crossing.assumed.first ?? crossing.named.first {
                // Nothing on this card is certain, and the other card's half is.
                if crossing.assumed.first != nil { try move(other, to: accountID, now: now, db) }
                found = .same(other.id, reason: "Same amount and shop, moments apart. One report named the card")
                if case .unclear(let ids) = own { similar = try ids.filter { try isStillOpen($0, candidate, db) } }
            } else if !crossing.similar.isEmpty {
                if case .unclear(let ids) = own { found = .unclear(ids + crossing.similar) } else { found = .unclear(crossing.similar) }
            }
        } else if found?.isCertain == true {
            stray = crossing.assumed.first
        }
        switch found ?? .distinct {
        case .same(let id, let reason):
            let report = candidate.observation(for: id, reason: reason)
            try attach(report, now: now, db)
            try name(id, as: candidate.kind, now: now, db)
            try adopt(report, paidWith: candidate.paymentMethod, on: id, now: now, db)
            if let stray { try absorb(stray, into: id, now: now, db) }
            try applyPayeeRule(to: id, now: now, db)
            for other in similar where other != id { try ask(whether: other, is: id, now: now, db) }
            let isOpen = try reconcileChecks(on: id, joining: report.id, now: now, db)
            try settleReversals(like: id, now: now, db)
            return isOpen || !similar.isEmpty ? .needsReview(id) : .attached(id)

        case .distinct:
            let id = try insertEntry(for: candidate, accountID: accountID, now: now, db)
            return candidate.needsCheck ? .needsReview(id) : .created(id)

        case .contradictory:
            // The same bank reference with another amount. Keep both, count neither blindly.
            var doubtful = candidate
            doubtful.needsCheck = true
            return .needsReview(try insertEntry(for: doubtful, accountID: accountID, now: now, db))

        case .unclear(let similar):
            let id = try insertEntry(for: candidate, accountID: accountID, now: now, db)
            for other in similar { try ask(whether: other, is: id, now: now, db) }
            return .needsReview(id)
        }
    }

    /// Whether a report is about a deleted payment rather than the one that is
    /// here. The nearer one in time has it.
    private static func isNearer(
        _ deletion: Deletion, than certain: LedgerEntry.ID?, to candidate: ObservationCandidate, _ db: Database
    ) throws -> Bool {
        guard let distance = deletion.distance, let certain, let entry = try LedgerEntry.fetchOne(db, key: certain) else { return true }
        let moment = try moment(of: entry, evidence(db, for: certain), near: candidate.eventAt, db)
        return distance < abs(moment.timeIntervalSince(candidate.eventAt))
    }

    private enum Match {
        case same(LedgerEntry.ID, reason: String)
        case distinct
        case contradictory
        /// Could be one of these. Both survive until the user decides.
        case unclear([LedgerEntry.ID])

        var isCertain: Bool { if case .same = self { true } else { false } }
    }

    private static func matchByReference(
        _ candidate: ObservationCandidate,
        accountID: Account.ID,
        _ db: Database
    ) throws -> Match? {
        guard let kind = candidate.referenceKind, let value = candidate.referenceValue else { return nil }
        let holders = try PaymentObservation.fetchAll(db, sql: """
            SELECT o.* FROM observation o JOIN ledgerEntry e ON e.id = o.entryID
            WHERE o.referenceKind = ? AND o.referenceValue = ? AND e.accountID = ?
            ORDER BY o.receivedAt, o.id
            """, arguments: [kind.rawValue, value, accountID])
            // Money coming back under the same reference is another movement.
            .filter { ($0.amountMinor < 0) == (candidate.amount.minorUnits < 0) }
        guard !holders.isEmpty else { return nil }

        let agreeing = holders.filter { $0.amount == candidate.amount }
        guard agreeing.count == holders.count else {
            // The bank posted this payment at another amount: a hold that settled.
            let posted = Set(holders.filter { $0.source == .statement }.map(\.entryID))
            return posted.count == 1 ? .unclear(Array(posted)) : .contradictory
        }
        let entries = Array(Set(agreeing.map(\.entryID))).sorted { $0.rawValue < $1.rawValue }
        return entries.count == 1 ? .same(entries[0], reason: "Same bank reference") : .unclear(entries)
    }

    /// Attaches only when another kind of source reports the same account, amount
    /// and shop within minutes. Anything less that still looks alike becomes a
    /// question.
    private static func matchBySimilarity(
        _ candidate: ObservationCandidate,
        accountID: Account.ID,
        _ db: Database
    ) throws -> Match {
        let day: TimeInterval = 24 * 3600
        // A bank may write twice about one payment to a card, days apart, and days
        // after the user said it was made.
        let isCardCredit = candidate.source == .email && candidate.accountHint?.instrument == .card && candidate.amount.minorUnits > 0
        // A statement gives the day a payment was posted, up to a few days later.
        let from = candidate.eventAt - (isCardCredit ? 6 : 2) * day, until = candidate.eventAt + 6 * day
        // The user may have moved it to another day than it was reported for.
        let nearby = try SQLRequest<LedgerEntry>(literal: """
            SELECT e.* FROM ledgerEntry e
            WHERE e.accountID = \(accountID) AND e.lifecycle <> 'scheduled' AND (
                e.occurredAt BETWEEN \(from) AND \(until)
                OR EXISTS (SELECT 1 FROM entryOverride v WHERE v.entryID = e.id AND v.field = 'date')
                    AND EXISTS (SELECT 1 FROM observation o WHERE o.entryID = e.id AND o.eventAt BETWEEN \(from) AND \(until))
            )
            ORDER BY e.occurredAt, e.id
            """).fetchAll(db)

        let aliases = try knownAliases(db)
        /// None of these has heard from this source yet.
        var certain: [(id: LedgerEntry.ID, distance: TimeInterval)] = []
        /// The same alert through another channel, or stamped by the bank with the
        /// very same time. Several of these are interchangeable.
        var identical: [LedgerEntry.ID] = []
        var posted: [(id: LedgerEntry.ID, days: Int)] = []
        var possible: [LedgerEntry.ID] = []
        for entry in nearby {
            let evidence = try evidence(db, for: entry.id)
            let moment = try moment(of: entry, evidence, near: candidate.eventAt, db)
            if isPostedOnly(evidence) {
                switch likeness(of: candidate, toPosted: entry, on: moment, evidence: evidence, aliases) {
                case .certain: posted.append((entry.id, BankDate.days(from: candidate.eventAt, to: moment)))
                case .possible: possible.append(entry.id)
                case .none: break
                }
                continue
            }
            if isSameAlert(candidate, evidence) || isForwardedAgain(candidate, evidence) {
                identical.append(entry.id)
                continue
            }
            if isCardCredit, entry.amount == candidate.amount, entry.kind == .cardRepayment || candidate.kind == .cardRepayment,
               evidence.contains(where: { $0.source == .manual || $0.source == .email && $0.parserVersion != candidate.parserVersion }) {
                possible.append(entry.id)
                continue
            }
            let distance = abs(moment.timeIntervalSince(candidate.eventAt))
            guard reported(candidate.amount, by: entry, evidence), distance <= day else { continue }
            switch likeness(of: candidate, to: entry, at: moment, evidence: evidence, aliases) {
            case .certain:
                certain.append((entry.id, distance))
                if candidate.isEventTimeExact, evidence.contains(where: { !$0.isFromWallet && $0.eventAt == candidate.eventAt }) {
                    identical.append(entry.id)
                }
            case .possible: possible.append(entry.id)
            case .none: break
            }
        }
        if let first = identical.first { return .same(first, reason: "The same alert, seen another way") }
        // Two purchases minutes apart each get a report from every source. The
        // nearest in time takes this one, and the next report finds the other.
        if let nearest = certain.min(by: { $0.distance < $1.distance }) {
            return .same(nearest.id, reason: "Same account, amount and shop, moments apart")
        }
        // Rows of the same shop and amount are interchangeable, so the nearest will do.
        if let nearest = posted.min(by: { $0.days < $1.days }) {
            return .same(nearest.id, reason: "On your statement with the same amount and shop")
        }
        return possible.isEmpty ? .distinct : .unclear(possible)
    }

    /// Whether an entry is about this amount. The user may count only a part of
    /// what was paid, and the whole of it stays with its evidence.
    static func reported(_ amount: Money, by entry: LedgerEntry, _ evidence: [PaymentObservation]) -> Bool {
        entry.amount == amount || evidence.contains { $0.amount == amount }
    }

    /// When a payment was made, for comparing it with a report. A time the user
    /// chose is theirs, so there its reports say it.
    private static func moment(of entry: LedgerEntry, _ evidence: [PaymentObservation], near time: Date, _ db: Database) throws -> Date {
        guard try overrides(db, for: entry.id).contains(.date) else { return entry.occurredAt }
        return evidence.filter { $0.source != .manual }.map(\.eventAt)
            .min { abs($0.timeIntervalSince(time)) < abs($1.timeIntervalSince(time)) } ?? entry.occurredAt
    }

    /// One SMS delivered and pasted, one email from Gmail and from Mail, or one
    /// message by SMS and from the bank's app: read the same way, saying the same
    /// thing about the same moment. Within one channel that proves nothing,
    /// because two purchases can read alike.
    private static func isSameAlert(_ candidate: ObservationCandidate, _ evidence: [PaymentObservation]) -> Bool {
        guard !evidence.contains(where: { $0.source == candidate.source && $0.sourceScope == candidate.sourceScope }) else { return false }
        return evidence.contains {
            // An app's notification and an SMS both arrive at once, so for them a
            // day in common isn't enough.
            ($0.source == candidate.source || candidate.isEventTimeExact || candidate.referenceValue != nil
                || abs($0.receivedAt.timeIntervalSince(candidate.receivedAt)) <= 15 * 60)
                && $0.parserVersion == candidate.parserVersion && $0.amount == candidate.amount && $0.status == candidate.status
                && $0.merchantText.lowercased() == candidate.merchantText.lowercased()
                && $0.referenceKind == candidate.referenceKind && $0.referenceValue == candidate.referenceValue
                && (candidate.isEventTimeExact ? $0.eventAt == candidate.eventAt : BankDate.days(from: $0.eventAt, to: candidate.eventAt) == 0)
        }
    }

    /// One bank email forwarded twice has two IDs in the mailbox, but the bank
    /// sent it once. Only the very same second, card, amount and shop will do.
    private static func isForwardedAgain(_ candidate: ObservationCandidate, _ evidence: [PaymentObservation]) -> Bool {
        candidate.isSentToTheSecond == true && evidence.contains {
            $0.source == candidate.source && $0.sourceScope == candidate.sourceScope
                && $0.receivedAt == candidate.receivedAt && $0.eventAt == candidate.eventAt
                && $0.parserVersion == candidate.parserVersion && $0.amount == candidate.amount && $0.status == candidate.status
                && $0.merchantText.lowercased() == candidate.merchantText.lowercased()
        }
    }

    private enum Likeness { case certain, possible, none }

    /// Nothing but a statement, and perhaps the user, has reported this payment.
    static func isPostedOnly(_ evidence: [PaymentObservation]) -> Bool {
        evidence.contains { $0.source == .statement } && evidence.allSatisfy { $0.source == .statement || $0.source == .manual }
    }

    /// A tap or an alert that comes after the statement row it belongs to.
    private static func likeness(
        of candidate: ObservationCandidate,
        toPosted entry: LedgerEntry,
        on moment: Date,
        evidence: [PaymentObservation],
        _ aliases: [Set<String>]
    ) -> Likeness {
        let days = BankDate.days(from: candidate.eventAt, to: moment)
        let shop = shopLikeness(candidate, entry, evidence, aliases)
        // Under its own name, a payment the user called a transfer is still that one.
        guard candidate.status != .failed, (-1...5).contains(days),
              !entry.kind.isMovement || candidate.kind == .unresolved || candidate.kind.isMovement || shop != .different,
              (entry.amountMinor < 0) == (candidate.amount.minorUnits < 0),
              !evidence.contains(where: { $0.referenceKind != nil && $0.referenceKind == candidate.referenceKind && $0.referenceValue != candidate.referenceValue })
        else { return .none }
        if reported(candidate.amount, by: entry, evidence) {
            return days > 4 ? .none : shop.isSameShop && days >= 0 ? .certain : .possible
        }
        guard entry.currencyCode == candidate.amount.currencyCode else {
            // The statement gives the price in rupees.
            return shop.isSameShop && days >= 0 ? .possible : .none
        }
        // A hold that settled at another amount. Only the user can say so.
        return shop.isSameShop && isPlausibleSettlement(candidate.amount.minorUnits, entry.amountMinor) ? .possible : .none
    }

    static func isPlausibleSettlement(_ first: Int64, _ second: Int64) -> Bool {
        let low = min(abs(first), abs(second)), high = max(abs(first), abs(second))
        return high <= low * 2
    }

    private static func likeness(
        of candidate: ObservationCandidate,
        to entry: LedgerEntry,
        at moment: Date,
        evidence: [PaymentObservation],
        _ aliases: [Set<String>]
    ) -> Likeness {
        // A decline and a success moments apart are a retry. Only a tap, which
        // knows neither, can belong to either.
        let isDeclined = candidate.status == .failed
        if isDeclined != (entry.lifecycle == .failed) {
            let undecidedIsTap = isDeclined
                ? !evidence.isEmpty && evidence.allSatisfy { $0.status == .provisional }
                : candidate.status == .provisional
            guard undecidedIsTap else { return .none }
        }

        let minutes = abs(moment.timeIntervalSince(candidate.eventAt)) / 60
        let shop = shopLikeness(candidate, entry, evidence, aliases)
        let hasOtherReference = evidence.contains {
            $0.referenceKind != nil && $0.referenceKind == candidate.referenceKind && $0.referenceValue != candidate.referenceValue
        }

        // Two bank references mean two payments, unless they are so close that
        // a double charge is worth a look.
        if hasOtherReference { return shop != .different && minutes <= 10 ? .possible : .none }

        // One source reports each payment once, so a second report is normally a
        // second purchase. Without a time of day that can't be told apart.
        if evidence.contains(where: { $0.source == candidate.source && $0.sourceScope == candidate.sourceScope }) {
            if isDeclined { return .none } // Two declines add nothing, twice.
            // Wallet speaks up at once, and never of an earlier day.
            let window: Double = candidate.isEventTimeExact || candidate.isFromWallet ? 10 : 24 * 60
            return shop != .different && minutes <= window ? .possible : .none
        }

        // What the posted row says about time and shop, the other reports say better.
        let evidence = evidence.filter { $0.source != .statement }

        // The user can answer for what they typed: it may be this payment, or one
        // of two at the same shop.
        if evidence.allSatisfy({ $0.source == .manual }) { return .possible }

        // An alert that prints no time still arrives within moments. Paste and the
        // Mail automation may come hours later, and noon only stands for a day.
        let isTimely = candidate.isTimely && evidence.contains { $0.isTimely && abs($0.eventAt.timeIntervalSince(candidate.eventAt)) <= 15 * 60 }
        // Wallet says "Blue Tokai Coffee" where the bank adds the company and the
        // city. Moments apart, one name inside the other is the same shop.
        if isTimely, !entry.kind.isMovement, !hasPrintedTimeApart(from: evidence, candidate), isOneMoment(moment, candidate.eventAt, shop) {
            return .certain
        }
        // Two printed times hours apart are two purchases, however alike.
        let isTimed = candidate.isEventTimeExact && evidence.contains(where: \.isTimed)
        return minutes <= (shop == .different || isTimed ? 60 : 24 * 60) ? .possible : .none
    }

    // MARK: - Writing

    /// A tap knows best when, how and where the user paid, and an alert knows it
    /// better than a statement. Taking that over here gives the same entry in
    /// whichever order they came.
    private static func adopt(
        _ tap: PaymentObservation, paidWith method: LedgerEntry.PaymentMethod?, on id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard var entry = try LedgerEntry.fetchOne(db, key: id) else { return }
        let others = try evidence(db, for: id).filter { ($0.source, $0.sourceItemID) != (tap.source, tap.sourceItemID) }
        // A tap knows the moment better than Wallet's notification about it.
        let isBest = tap.source == .wallet || tap.isFromWallet && !others.contains { $0.source == .wallet }
        // What the user typed stays as they typed it.
        guard isBest || isPostedOnly(others), !others.contains(where: { $0.source == .manual }) else { return }
        let edited = try overrides(db, for: id)
        if let method { entry.paymentMethod = method }
        if !edited.contains(.date) { entry.occurredAt = tap.eventAt }
        if !edited.contains(.merchant), !tap.merchantText.isEmpty {
            try rename(&entry, to: tap.merchantText, db)
        }
        entry.updatedAt = now
        try entry.update(db)
    }

    /// A source that knows what a payment was settles it for one that didn't,
    /// unless the user already has.
    private static func name(_ id: LedgerEntry.ID, as kind: LedgerEntry.Kind, now: Date, _ db: Database) throws {
        guard kind == .purchase, var entry = try LedgerEntry.fetchOne(db, key: id), entry.kind == .unresolved, entry.amountMinor < 0,
              try !overrides(db, for: id).contains(.kind) else { return }
        entry.kind = kind
        let decision = try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName))
        entry.categoryID = decision.categoryID
        entry.categorySource = decision.source
        entry.updatedAt = now
        try entry.update(db)
    }

    /// Joins a tap filed under an assumed card with its purchase on the card that
    /// was named. What the user changed on it is theirs to give up.
    private static func absorb(_ stray: LedgerEntry, into id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        let moved = try evidence(db, for: stray.id), own = try evidence(db, for: id)
        // Both heard from the same source, so they are two purchases.
        guard !moved.contains(where: { one in own.contains { $0.source == one.source && $0.sourceScope == one.sourceScope } }) else { return }
        guard try !hasLink(stray.id, id, db), var entry = try LedgerEntry.fetchOne(db, key: id) else { return }
        guard try overrides(db, for: stray.id).isEmpty, stray.note.isEmpty || entry.note.isEmpty else {
            return try ask(whether: stray.id, is: id, now: now, db)
        }
        if entry.note.isEmpty, !stray.note.isEmpty {
            entry.note = stray.note
            entry.updatedAt = now
            try entry.update(db)
        }
        try db.execute(sql: "UPDATE observation SET entryID = ? WHERE entryID = ?", arguments: [id, stray.id])
        try carryLinks(from: stray.id, to: id, db)
        try LedgerEntry.deleteOne(db, key: stray.id)
        for report in try evidence(db, for: id) where report.isFromWallet { try adopt(report, paidWith: .applePay, on: id, now: now, db) }
    }

    /// Asks once. The user's answer to the same question stays.
    static func ask(whether other: LedgerEntry.ID, is id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard try !hasLink(other, id, db) else { return }
        try EntryLink(kind: .possibleDuplicate, from: other, to: id, state: .open, createdAt: now).insert(db)
    }

    private static func hasLink(_ first: LedgerEntry.ID, _ second: LedgerEntry.ID, _ db: Database) throws -> Bool {
        try !EntryLink
            .filter(Column("kind") == EntryLink.Kind.possibleDuplicate.rawValue)
            .filter([first, second].contains(Column("fromEntryID")) && [first, second].contains(Column("toEntryID")))
            .isEmpty(db)
    }

    /// Whether a look-alike is worth asking about once this report has found its
    /// purchase. One this source reported, or a bank at another shop, is not it.
    private static func isStillOpen(_ id: LedgerEntry.ID, _ candidate: ObservationCandidate, _ db: Database) throws -> Bool {
        guard let entry = try LedgerEntry.fetchOne(db, key: id) else { return false }
        let evidence = try evidence(db, for: id)
        return try !evidence.contains { $0.source == candidate.source && $0.sourceScope == candidate.sourceScope }
            && !(evidence.contains(where: \.isTimely) && shopLikeness(candidate, entry, evidence, knownAliases(db)) == .different)
    }

    static func nearest(to moment: Date, of entries: [LedgerEntry]) -> LedgerEntry? {
        entries.min { abs($0.occurredAt.timeIntervalSince(moment)) < abs($1.occurredAt.timeIntervalSince(moment)) }
    }

    /// Changes the shop, and the category with it unless the user chose that.
    static func rename(_ entry: inout LedgerEntry, to name: String, _ db: Database) throws {
        let merchant = MerchantIdentity(name: name)
        entry.merchantName = name
        guard merchant.key != entry.merchantKey else { return }
        entry.merchantKey = merchant.key
        guard entry.kind.isCategorizable, entry.categorySource != .explicit else { return }
        let decision = try CategoryResolver.decide(db, for: merchant)
        entry.categoryID = decision.categoryID
        entry.categorySource = decision.source
    }

    static func insertEntry(
        for candidate: ObservationCandidate,
        id: LedgerEntry.ID = .make(),
        accountID: Account.ID,
        now: Date,
        _ db: Database
    ) throws -> LedgerEntry.ID {
        let merchant = MerchantIdentity(name: candidate.merchantText)
        let decision = candidate.kind.isCategorizable
            ? try CategoryResolver.decide(db, for: merchant)
            : CategoryResolver.Decision(categoryID: nil, source: nil)
        let observation = candidate.observation(for: id, reason: "First sign of this payment")
        let name = candidate.merchantText.isEmpty
            ? EntryDraft.placeholderName(kind: candidate.kind, paymentMethod: candidate.paymentMethod)
            : candidate.merchantText
        try LedgerEntry(
            id: id,
            accountID: accountID,
            kind: candidate.kind,
            lifecycle: observation.effectiveStatus,
            amount: candidate.amount,
            merchantName: name,
            merchantKey: merchant.key,
            categoryID: decision.categoryID,
            categorySource: decision.source,
            paymentMethod: candidate.paymentMethod,
            occurredAt: candidate.eventAt,
            postedAt: observation.effectiveStatus == .posted ? candidate.eventAt : nil,
            createdAt: now
        ).insert(db)
        try observation.insert(db)
        try applyPayeeRule(to: id, now: now, db)
        try settleReversals(like: id, now: now, db)
        return id
    }

    /// Money back for a payment that failed takes off what that payment added. If
    /// the debit was never here, there is nothing to take off.
    ///
    /// Everything of this amount on the account is matched afresh, so it makes no
    /// difference what arrived, or was decided, first.
    static func settleReversals(like id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard let entry = try LedgerEntry.fetchOne(db, key: id) else { return }
        try settleReversals(returnKeys(of: entry, db), now: now, db)
    }

    static func settleReversals(_ keys: Set<ReturnKey>, now: Date, _ db: Database) throws {
        for key in keys.sorted(by: { ($0.accountID.rawValue, $0.amount.minorUnits) < ($1.accountID.rawValue, $1.amount.minorUnits) }) {
            try settleReversals(of: key.amount, on: key.accountID, now: now, db)
        }
    }

    /// What money that came back is looked up by.
    struct ReturnKey: Hashable {
        var accountID: Account.ID
        var amount: Money
    }

    /// A payment comes back whole, even if the user counts only a part of it.
    static func returnKeys(of entry: LedgerEntry, _ evidence: [PaymentObservation]) -> Set<ReturnKey> {
        Set(([entry.amount] + evidence.map(\.amount)).map { ReturnKey(accountID: entry.accountID, amount: $0.magnitude) })
    }

    static func returnKeys(of entry: LedgerEntry, _ db: Database) throws -> Set<ReturnKey> {
        returnKeys(of: entry, try evidence(db, for: entry.id))
    }

    /// Entries of this amount, for the `ledgerEntry` table aliased as `e`, and
    /// those the user cut down to a part of it.
    private static func amounts(to minorUnits: Int64, _ key: ReturnKey) -> SQL {
        """
        (e.accountID = \(key.accountID) AND e.currencyCode = \(key.amount.currencyCode) AND (
            e.amountMinor = \(minorUnits)
            OR EXISTS (SELECT 1 FROM entryOverride v WHERE v.entryID = e.id AND v.field = 'amount') AND EXISTS (
                SELECT 1 FROM observation o
                WHERE o.entryID = e.id AND o.amountMinor = \(minorUnits) AND o.currencyCode = e.currencyCode
            )
        ))
        """
    }

    private static func settleReversals(of amount: Money, on accountID: Account.ID, now: Date, _ db: Database) throws {
        let key = ReturnKey(accountID: accountID, amount: amount)
        func sides(_ minorUnits: Int64) throws -> [ReturnSide] {
            try SQLRequest<LedgerEntry>(literal: """
                SELECT e.* FROM ledgerEntry e
                WHERE \(amounts(to: minorUnits, key)) AND e.lifecycle NOT IN ('failed', 'scheduled')
                ORDER BY e.occurredAt, e.id
                """).fetchAll(db)
                .map { ReturnSide(entry: $0, evidence: try evidence(db, for: $0.id), isUsers: try overrides(db, for: $0.id).contains(.kind)) }
        }
        let whole = amount.magnitude.minorUnits
        var open = try sides(whole).filter(\.isReversal)
        guard !open.isEmpty else { return }
        var debits = try sides(-whole)
        // The bank's own number says which payment came back, so those go first.
        // Without one any that fits will do, but a payment comes back only once.
        for goesByNumber in [true, false] {
            for credit in open {
                let matches = debits.filter { goesByNumber ? credit.names($0) : credit.fits($0) }
                guard let debit = matches.first(where: { $0.isSpending && $0.isWhole(for: credit) }) ?? matches.first(where: \.isSpending) ?? matches.first
                else { continue }
                debits.removeAll { $0.entry.id == debit.entry.id }
                open.removeAll { $0.entry.id == credit.entry.id }
                try settle(credit, against: debit, now: now, db)
            }
        }
        for credit in open where credit.entry.kind == .refund { try change(credit, to: .income, now: now, db) }
    }

    private static func settle(_ credit: ReturnSide, against debit: ReturnSide, now: Date, _ db: Database) throws {
        let isWhole = debit.isWhole(for: credit)
        guard !debit.isSpending || !isWhole else { return try change(credit, to: .refund, now: now, db) }
        // Not counted as spending, or only a part of it is, so taking the whole off
        // would be too much. Once it is sure that this very payment came back,
        // neither side ever moved anything.
        guard credit.entry.lifecycle.certainty >= LedgerEntry.Lifecycle.confirmed.certainty, isWhole || !debit.isUsers else {
            return try change(credit, to: .income, now: now, db)
        }
        guard !credit.isUsers else { return }
        try change(credit, to: .ownTransfer, now: now, db)
        guard debit.entry.kind != .ownTransfer else { return }
        try EntryLink.filter(["transferCounterpart", "possibleTransfer"].contains(Column("kind")))
            .filter(Column("fromEntryID") == debit.entry.id || Column("toEntryID") == debit.entry.id).deleteAll(db)
        var entry = debit.entry
        entry.kind = .ownTransfer
        entry.categoryID = nil
        entry.categorySource = nil
        entry.updatedAt = now
        try entry.update(db)
    }

    private static func change(_ credit: ReturnSide, to kind: LedgerEntry.Kind, now: Date, _ db: Database) throws {
        guard credit.canChange || kind == .ownTransfer, credit.entry.kind != kind else { return }
        var entry = credit.entry
        let decision = kind.isCategorizable ? try CategoryResolver.decide(db, for: MerchantIdentity(name: entry.merchantName)) : nil
        entry.kind = kind
        entry.categoryID = decision?.categoryID
        entry.categorySource = decision?.source
        entry.updatedAt = now
        try entry.update(db)
    }

    /// What `settleReversals` could change along with these entries.
    static func reversalPartners(of ids: [LedgerEntry.ID], _ db: Database) throws -> Set<LedgerEntry.ID> {
        try LedgerEntry.filter(ids.contains(Column("id"))).fetchAll(db).reduce(into: []) {
            for key in try returnKeys(of: $1, db) { try $0.formUnion(reversalPartners(ofAmount: key.amount, on: key.accountID, db)) }
        }
    }

    static func reversalPartners(ofAmount amount: Money, on accountID: Account.ID, _ db: Database) throws -> Set<LedgerEntry.ID> {
        let whole = amount.magnitude.minorUnits, key = ReturnKey(accountID: accountID, amount: amount)
        return Set(try SQLRequest<LedgerEntry.ID>(literal: """
            SELECT e.id FROM ledgerEntry e WHERE \(amounts(to: whole, key)) OR \(amounts(to: -whole, key))
            """).fetchAll(db))
    }

    /// After the report `joined` was added to an entry, decides whether the user
    /// still has to look at it. The answer does not depend on the order things
    /// arrived in.
    @discardableResult
    static func reconcileChecks(on id: LedgerEntry.ID, joining joined: PaymentObservation.ID, now: Date, _ db: Database) throws -> Bool {
        var evidence = try evidence(db, for: id)
        let isConfirmedByUser = try overrides(db, for: id).contains(.lifecycle)
        func claimsSuccess(_ reports: [PaymentObservation]) -> Bool {
            isConfirmedByUser || reports.contains { $0.status == .confirmed || $0.status == .posted }
        }
        let isSuccess = claimsSuccess(evidence)
        // A decline and a success that were both here were asked about already.
        let wasAsked = claimsSuccess(evidence.filter { $0.id != joined })
        // A tap agrees on the amount but can't say the payment went through.
        let isIndependentlyBacked = evidence.contains { !$0.needsCheck && ($0.status == .confirmed || $0.status == .posted) }

        for index in evidence.indices {
            let isContradicted = evidence[index].status == .failed && isSuccess && (evidence[index].needsCheck || evidence[index].id == joined || !wasAsked)
            // A trusted report of the same payment vouches for a reading Daijin
            // was unsure about. A new statement layout is the user's to check.
            let isVouchedFor = isIndependentlyBacked && evidence[index].source != .statement
            let needsCheck = isContradicted || (evidence[index].needsCheck && !isVouchedFor)
            guard needsCheck != evidence[index].needsCheck else { continue }
            evidence[index].needsCheck = needsCheck
            try evidence[index].update(db)
        }
        if var entry = try LedgerEntry.fetchOne(db, key: id) {
            let strongest = evidence.map(\.effectiveStatus).max { $0.certainty < $1.certainty }
            if let strongest, strongest.certainty > entry.lifecycle.certainty {
                entry.lifecycle = strongest
                if strongest == .posted { entry.postedAt = evidence.first { $0.status == .posted }?.eventAt }
                entry.updatedAt = now
                try entry.update(db)
            }
        }
        return evidence.contains(where: \.needsCheck)
    }
}

/// A payment, or the money that came back for one.
private struct ReturnSide {
    var entry: LedgerEntry
    var evidence: [PaymentObservation]
    /// The user said what it is.
    var isUsers: Bool

    var isSpending: Bool { entry.kind == .purchase || entry.kind == .fee }
    /// Whether all that came back is what this counts for.
    func isWhole(for credit: ReturnSide) -> Bool { entry.amountMinor == -credit.entry.amountMinor }
    private var hasNumber: Bool { evidence.contains { $0.referenceKind != nil } }

    /// Whether this is money back that can belong to a payment here. What the user
    /// called income is income.
    var isReversal: Bool {
        guard evidence.contains(where: \.isReversal) else { return false }
        return entry.kind == .refund || !isUsers && [.income, .ownTransfer].contains(entry.kind)
    }

    /// Whether its kind only follows from the payment it belongs to. A statement
    /// says by itself that something is a refund.
    var canChange: Bool { !isUsers && (entry.kind != .refund || evidence.allSatisfy(\.isReversal)) }

    func names(_ debit: ReturnSide) -> Bool {
        evidence.contains { own in
            debit.evidence.contains { own.referenceKind != nil && $0.referenceKind == own.referenceKind && $0.referenceValue == own.referenceValue }
        }
    }

    /// A payment under another number is another payment, and a UPI payment never
    /// went through a card machine.
    func fits(_ debit: ReturnSide) -> Bool {
        let day: TimeInterval = 86_400
        guard entry.kind != .ownTransfer, debit.isSpending,
              (entry.occurredAt - 10 * day...entry.occurredAt + day).contains(debit.entry.occurredAt) else { return false }
        return !(hasNumber && (debit.hasNumber || debit.entry.paymentMethod == .card))
    }
}

extension IngestOutcome {
    /// The entry it is part of now.
    var entryID: LedgerEntry.ID? {
        switch self {
        case .created(let id), .attached(let id), .needsReview(let id): id
        case .needsAccount, .needsAmount, .noted, .replay: nil
        }
    }

    /// Stored with the item's ID.
    var code: String {
        switch self {
        case .created: "created"
        case .attached: "attached"
        case .needsReview: "review"
        case .needsAccount: "held"
        case .needsAmount: "draft"
        case .noted: LedgerStore.billOutcome
        // Seen before, or of a payment the user deleted. Only the second is stored.
        case .replay: "deleted"
        }
    }
}

extension ObservationCandidate {
    func observation(for entryID: LedgerEntry.ID, reason: String) -> PaymentObservation {
        PaymentObservation(
            entryID: entryID,
            source: source,
            transport: transport,
            sourceScope: sourceScope,
            sourceItemID: sourceItemID,
            reference: referenceKind.flatMap { kind in referenceValue.map { (kind, $0) } },
            amount: amount,
            merchantText: merchantText,
            status: status,
            eventAt: eventAt,
            receivedAt: receivedAt,
            parserVersion: parserVersion,
            matchReason: reason,
            needsCheck: needsCheck
        )
    }
}

extension ObservationCandidate {
    /// Whether `eventAt` is within moments of the payment.
    var isTimely: Bool { isEventTimeExact || eventAt == receivedAt && transport.isPrompt }
}

private extension PaymentObservation.Transport {
    /// Reaches Daijin within moments of the bank sending it.
    var isPrompt: Bool { self != .paste && self != .localMail }
}

extension PaymentObservation {
    /// A bank's word about money returned to an account. An SMS doesn't say whether
    /// a shop or the bank itself gave it back.
    var isReversal: Bool {
        amountMinor > 0 && ([.sms, .notification].contains(source) && parserVersion.contains(".account.refund/")
            || source == .email && Self.isReversal(parserVersion))
    }
    static func isReversal(_ emailVersion: String) -> Bool {
        emailVersion.contains(".account.reversal/") || emailVersion.contains(".account.reversed/")
    }

    /// Whether `eventAt` is within moments of the payment.
    var isTimely: Bool { isTimed || source != .statement && source != .manual && eventAt == receivedAt && transport.isPrompt }

    /// Whether the payment's own time is known, rather than its day or its arrival.
    var isTimed: Bool {
        switch source {
        case .wallet: true
        case .sms, .email, .notification: eventAt != receivedAt && eventAt != BankDate.noon(of: eventAt)
        case .statement, .manual: false
        }
    }
}

/// How two reports of a shop's name compare.
enum MerchantLikeness {
    var isSameShop: Bool { self == .same || self == .extended }

    case same
    /// Every word of one name is in the other, which only adds to it, or one is
    /// the company known to own the other.
    case extended
    /// The same gateway, which stands in for many shops. Says something only at
    /// the same moment.
    case sameGateway
    /// The names share a word, or one is missing or belongs to a gateway.
    case compatible
    case different

    init(_ name: String, _ others: [String]) {
        let identity = MerchantIdentity(name: name)
        let known = others.map(MerchantIdentity.init(name:)).filter(\.canBeRemembered)
        guard identity.canBeRemembered, !known.isEmpty else {
            let isSame = identity.isGateway && !identity.key.isEmpty && others.contains { MerchantIdentity(name: $0).key == identity.key }
            self = isSame ? .sameGateway : .compatible
            return
        }
        if known.contains(where: { $0.key == identity.key }) {
            self = .same
            return
        }
        // One may print the shop and the other the company that owns it.
        if known.contains(where: { KnownShops.isOwner($0.key, of: identity.key) || KnownShops.isOwner(identity.key, of: $0.key) }) {
            self = .extended
            return
        }
        let words = Set(identity.key.split(separator: " "))
        let others = known.map { Set($0.key.split(separator: " ")) }
        let extends = others.contains { other in
            let shorter = words.count < other.count ? words : other
            // "The" or "MG" alone doesn't name a shop.
            return (words.isSubset(of: other) || other.isSubset(of: words)) && shorter.contains { $0.count >= 4 }
        }
        self = extends ? .extended : others.contains { !words.isDisjoint(with: $0) } ? .compatible : .different
    }
}
