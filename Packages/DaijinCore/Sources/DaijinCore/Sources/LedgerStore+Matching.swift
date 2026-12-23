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
        guard try !Self.isKnown(candidate, db) else { return .replay }

        guard let accountID = try Self.resolveAccount(for: candidate, db) else {
            try HeldObservation(candidate).insert(db)
            try Self.remember(candidate, outcome: "held", now: now, db)
            return .needsAccount
        }
        let outcome = try Self.settle(candidate, accountID: accountID, now: now, db)
        try Self.remember(candidate, outcome: outcome.code, now: now, db)
        return outcome
    }

    // MARK: - Replays

    private static func isKnown(_ candidate: ObservationCandidate, _ db: Database) throws -> Bool {
        let key: StatementArguments = [candidate.source.rawValue, candidate.sourceScope, candidate.sourceItemID]
        // `sourceItem` outlives a deleted entry, so deleting one is final.
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM observation WHERE source = ? AND sourceScope = ? AND sourceItemID = ?)
                OR EXISTS (
                    SELECT 1 FROM sourceItem
                    WHERE source = ? AND sourceScope = ? AND sourceItemID = ? AND outcome <> 'unreadable'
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

        let bound = try Account.ID.fetchOne(db, sql: """
            SELECT accountID FROM accountBinding
            WHERE source = ? AND sourceScope = ? AND issuer = ? AND instrument = ? AND digits = ?
            """, arguments: [
                candidate.source.rawValue, candidate.sourceScope, hint.issuer.rawValue, hint.instrument.rawValue, hint.digits,
            ])
        if let bound { return bound }
        return try accountNamed(by: hint, db)
    }

    static func accountNamed(by hint: AccountHint, _ db: Database) throws -> Account.ID? {
        guard Account.isValidLastFour(hint.digits), hint.issuer != .other else { return nil }
        let kind: Account.Kind = hint.instrument == .card ? .creditCard : .bank
        let matches = try Account
            .filter(Column("issuer") == hint.issuer.rawValue && Column("lastFour") == hint.digits)
            .filter(Column("kind") == kind.rawValue && Column("isArchived") == false)
            .fetchAll(db)
        return matches.count == 1 ? matches[0].id : nil
    }

    // MARK: - Matching

    static func settle(
        _ candidate: ObservationCandidate,
        accountID: Account.ID,
        now: Date,
        _ db: Database
    ) throws -> IngestOutcome {
        switch try match(candidate, accountID: accountID, db) {
        case .same(let id, let reason):
            try attach(candidate.observation(for: id, reason: reason), now: now, db)
            try adopt(candidate, on: id, now: now, db)
            return try reconcileChecks(on: id, now: now, db) ? .needsReview(id) : .attached(id)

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
            for other in similar {
                try EntryLink(kind: .possibleDuplicate, from: other, to: id, state: .open, createdAt: now).insert(db)
            }
            return .needsReview(id)
        }
    }

    private enum Match {
        case same(LedgerEntry.ID, reason: String)
        case distinct
        case contradictory
        /// Could be one of these. Both survive until the user decides.
        case unclear([LedgerEntry.ID])
    }

    private static func match(_ candidate: ObservationCandidate, accountID: Account.ID, _ db: Database) throws -> Match {
        if let match = try matchByReference(candidate, accountID: accountID, db) { return match }
        return try matchBySimilarity(candidate, accountID: accountID, db)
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
    /// and shop within minutes, and exactly one entry fits. Anything less that
    /// still looks alike becomes a question.
    private static func matchBySimilarity(
        _ candidate: ObservationCandidate,
        accountID: Account.ID,
        _ db: Database
    ) throws -> Match {
        let day: TimeInterval = 24 * 3600
        // A statement gives the day a payment was posted, up to a few days later.
        let nearby = try LedgerEntry
            .filter(Column("accountID") == accountID && Column("lifecycle") != LedgerEntry.Lifecycle.scheduled.rawValue)
            .filter((candidate.eventAt - 2 * day...candidate.eventAt + 6 * day).contains(Column("occurredAt")))
            .order(Column("occurredAt"), Column("id"))
            .fetchAll(db)

        var certain: [LedgerEntry.ID] = []
        var posted: [(id: LedgerEntry.ID, days: Int)] = []
        var possible: [LedgerEntry.ID] = []
        for entry in nearby {
            let evidence = try evidence(db, for: entry.id)
            if isPostedOnly(evidence) {
                switch likeness(of: candidate, toPosted: entry, evidence: evidence) {
                case .certain: posted.append((entry.id, BankDate.days(from: candidate.eventAt, to: entry.occurredAt)))
                case .possible: possible.append(entry.id)
                case .none: break
                }
                continue
            }
            guard entry.amount == candidate.amount, abs(entry.occurredAt.timeIntervalSince(candidate.eventAt)) <= day else { continue }
            switch likeness(of: candidate, to: entry, evidence: evidence) {
            case .certain: certain.append(entry.id)
            case .possible: possible.append(entry.id)
            case .none: break
            }
        }
        if certain.count == 1 { return .same(certain[0], reason: "Same account, amount and shop, moments apart") }
        // Rows of the same shop and amount are interchangeable, so the nearest will do.
        if certain.isEmpty, let nearest = posted.min(by: { $0.days < $1.days }) {
            return .same(nearest.id, reason: "On your statement with the same amount and shop")
        }
        let similar = certain + possible
        return similar.isEmpty ? .distinct : .unclear(similar)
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
        evidence: [PaymentObservation]
    ) -> Likeness {
        let days = BankDate.days(from: candidate.eventAt, to: entry.occurredAt)
        let shop = MerchantLikeness(candidate.merchantText, [entry.merchantName] + evidence.map(\.merchantText))
        // Under its own name, a payment the user called a transfer is still that one.
        guard candidate.status != .failed, (-1...5).contains(days),
              !entry.kind.isMovement || candidate.kind == .unresolved || candidate.kind.isMovement || shop != .different,
              (entry.amountMinor < 0) == (candidate.amount.minorUnits < 0),
              !evidence.contains(where: { $0.referenceKind != nil && $0.referenceKind == candidate.referenceKind && $0.referenceValue != candidate.referenceValue })
        else { return .none }
        if entry.amount == candidate.amount {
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
        evidence: [PaymentObservation]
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

        let minutes = abs(entry.occurredAt.timeIntervalSince(candidate.eventAt)) / 60
        let shop = MerchantLikeness(candidate.merchantText, [entry.merchantName] + evidence.map(\.merchantText))
        let hasOtherReference = evidence.contains {
            $0.referenceKind != nil && $0.referenceKind == candidate.referenceKind && $0.referenceValue != candidate.referenceValue
        }

        // Two bank references mean two payments, unless they are so close that
        // a double charge is worth a look.
        if hasOtherReference { return shop != .different && minutes <= 10 ? .possible : .none }

        // One source reports each payment once, so a second report is normally a
        // second purchase. Without a time of day that can't be told apart.
        if evidence.contains(where: { $0.source == candidate.source }) {
            if isDeclined { return .none } // Two declines add nothing, twice.
            let window: Double = candidate.isEventTimeExact ? 10 : 24 * 60
            return shop != .different && minutes <= window ? .possible : .none
        }

        // What the posted row says about time and shop, the other reports say better.
        let evidence = evidence.filter { $0.source != .statement }

        // The user can answer for what they typed: it may be this payment, or one
        // of two at the same shop.
        if evidence.allSatisfy({ $0.source == .manual }) { return .possible }

        if shop == .same, minutes <= 15, candidate.isEventTimeExact, !entry.kind.isMovement {
            return .certain
        }
        // Wallet says "Blue Tokai Coffee" where the bank adds the company and the
        // city. Moments after a tap, one name inside the other is the same shop.
        let involvesTap = candidate.source == .wallet || (!evidence.isEmpty && evidence.allSatisfy { $0.source == .wallet })
        if shop == .extended, involvesTap, minutes <= 5, candidate.isEventTimeExact, !entry.kind.isMovement {
            return .certain
        }
        return minutes <= (shop == .different ? 60 : 24 * 60) ? .possible : .none
    }

    // MARK: - Writing

    /// A tap knows best when, how and where the user paid, and an alert knows it
    /// better than a statement. Taking that over here gives the same entry in
    /// whichever order they came.
    private static func adopt(_ tap: ObservationCandidate, on id: LedgerEntry.ID, now: Date, _ db: Database) throws {
        guard var entry = try LedgerEntry.fetchOne(db, key: id) else { return }
        let others = try evidence(db, for: id).filter { $0.source != tap.source }
        // What the user typed stays as they typed it.
        guard tap.source == .wallet || isPostedOnly(others), !others.contains(where: { $0.source == .manual }) else { return }
        let edited = try overrides(db, for: id)
        entry.paymentMethod = tap.paymentMethod
        if !edited.contains(.date) { entry.occurredAt = tap.eventAt }
        if !edited.contains(.merchant), !tap.merchantText.isEmpty {
            try rename(&entry, to: tap.merchantText, db)
        }
        entry.updatedAt = now
        try entry.update(db)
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
        return id
    }

    /// After evidence joined an entry, decides whether the user still has to
    /// look at it. The answer does not depend on the order things arrived in.
    @discardableResult
    static func reconcileChecks(on id: LedgerEntry.ID, now: Date, _ db: Database) throws -> Bool {
        var evidence = try evidence(db, for: id)
        let claimsSuccess = try evidence.contains { $0.status == .confirmed || $0.status == .posted }
            || overrides(db, for: id).contains(.lifecycle)
        // A tap agrees on the amount but can't say the payment went through.
        let isIndependentlyBacked = evidence.contains { !$0.needsCheck && ($0.status == .confirmed || $0.status == .posted) }

        for index in evidence.indices {
            let isContradicted = evidence[index].status == .failed && claimsSuccess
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

extension IngestOutcome {
    /// Stored with the item's ID.
    var code: String {
        switch self {
        case .created: "created"
        case .attached: "attached"
        case .needsReview: "review"
        case .needsAccount: "held"
        case .needsAmount: "draft"
        case .replay: "replay"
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

/// How two reports of a shop's name compare.
enum MerchantLikeness {
    var isSameShop: Bool { self == .same || self == .extended }

    case same
    /// Every word of one name is in the other, which only adds to it.
    case extended
    /// The names share a word, or one is missing or belongs to a gateway.
    case compatible
    case different

    init(_ name: String, _ others: [String]) {
        let identity = MerchantIdentity(name: name)
        let known = others.map(MerchantIdentity.init(name:)).filter(\.canBeRemembered)
        guard identity.canBeRemembered, !known.isEmpty else {
            self = .compatible
            return
        }
        if known.contains(where: { $0.key == identity.key }) {
            self = .same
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
