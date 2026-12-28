import Foundation
import GRDB

extension LedgerStore {
    // MARK: - Reading

    /// Every credit card in use, with what the bank last said about it.
    public func cardStandings() async throws -> [CardStanding] {
        try await writer.read { db in try Self.cardsInUse(db).map { try Self.standing(of: $0, db) } }
    }

    /// One card's page: how it stands, this cycle's spending and past bills.
    public func cardReport(for id: Account.ID, now: Date, calendar: Calendar) async throws -> CardReport {
        try await writer.read { db in
            guard let account = try Account.fetchOne(db, key: id), account.kind == .creditCard else { throw LedgerError.accountNotFound }
            let bills = try Self.billStatuses(of: id, db)
            let sinceStatement = bills.compactMap(\.bill.issuedAt).filter { $0 <= now }.max().flatMap { Self.cycle(since: $0, now: now) }
            let cycle = sinceStatement ?? SpendingPeriod(.month, containing: now, calendar: calendar).interval
            let filter = LedgerFilter(interval: cycle, accountID: id)
            let lines = try SpendingLedger.fetchLines(db, matching: filter)
            return CardReport(
                standing: try Self.standing(of: account, db),
                cycle: cycle,
                isStatementCycle: sinceStatement != nil,
                total: try SpendingLedger.total(db, matching: filter),
                categories: try Self.categories(db, lines: lines, unit: .month),
                payments: try Self.rows(db, ids: lines.map(\.entryID)),
                earlierBills: Array(bills.dropFirst())
            )
        }
    }

    static func cardsInUse(_ db: Database) throws -> [Account] {
        try Account
            .filter(Column("kind") == Account.Kind.creditCard.rawValue && Column("isArchived") == false)
            .order(Column("createdAt"), Column("name"))
            .fetchAll(db)
    }

    static func standing(of account: Account, _ db: Database) throws -> CardStanding {
        let limit = try CreditLimit.fetchOne(db, sql: """
            SELECT l.* FROM creditLimit l JOIN creditLimitCard c ON c.limitID = l.id WHERE c.accountID = ?
            """, arguments: [account.id])
        let covered = try limit.map { try CreditLimitCard.filter(Column("limitID") == $0.id).fetchAll(db).map(\.accountID) } ?? []
        let sharing = covered.filter { $0 != account.id }
        let latest = try latestFigures(of: [account.id] + sharing, needsWholeLimit: false, db)
        var bill = try billStatuses(of: account.id, onlyNewest: true, db).first
        if let known = bill?.bill {
            // One the user said no to doesn't take over what is left of this one.
            bill?.hasNext = try !CardBill
                .filter(Column("accountID") == account.id && Column("dueAt") > known.dueAt)
                .filter(Column("state") != CardBill.State.dismissed.rawValue)
                .isEmpty(db)
        }
        return CardStanding(
            account: account, limit: limit, sharing: sharing,
            used: latest?.figures.used(of: limit?.amount),
            available: latest?.figures.availableMinor.map(Money.inr(paise:)),
            seenAt: latest?.seenAt,
            bill: bill
        )
    }

    /// What a bank printed last about any of these cards, going by the moment it
    /// was about. An older email that arrives late changes nothing.
    private static func latestFigures(
        of cards: [Account.ID], needsWholeLimit: Bool, _ db: Database
    ) throws -> (figures: CardFigures, seenAt: Date)? {
        let isPrinted: SQL = needsWholeLimit
            ? "(s.limitMinor IS NOT NULL OR s.availableMinor IS NOT NULL AND s.owedMinor IS NOT NULL)"
            : "(s.availableMinor IS NOT NULL OR s.owedMinor IS NOT NULL)"
        let row = try SQLRequest<Row>(literal: """
            SELECT s.*, o.eventAt AS seenAt FROM cardSnapshot s
            JOIN observation o ON o.source = s.source AND o.sourceScope = s.sourceScope AND o.sourceItemID = s.sourceItemID
            JOIN ledgerEntry e ON e.id = o.entryID
            WHERE e.accountID IN \(cards) AND NOT o.needsCheck AND \(isPrinted)
            ORDER BY o.eventAt DESC, o.receivedAt DESC, o.sourceItemID DESC LIMIT 1
            """).fetchOne(db)
        return try row.map { (try CardSnapshot(row: $0).figures, $0["seenAt"]) }
    }

    /// The cycle that holds `now`, when a statement came on this day.
    private static func cycle(since issued: Date, now: Date) -> DateInterval? {
        guard issued <= now else { return nil }
        let calendar = BankDate.calendar
        let months = calendar.dateComponents([.month], from: issued, to: now).month ?? 0
        // Counted from the first one, so the 31st doesn't wear down to the 28th.
        guard let start = calendar.date(byAdding: .month, value: months, to: issued),
              let end = calendar.date(byAdding: .month, value: months + 1, to: issued) else { return nil }
        return DateInterval(start: start, end: end)
    }

    // MARK: - Bills

    /// The bills the user agreed to, newest first.
    ///
    /// - Parameter onlyNewest: Leaves out the bills that can't change what the
    ///   newest one says.
    static func billStatuses(of card: Account.ID, onlyNewest: Bool = false, _ db: Database) throws -> [BillStatus] {
        var bills = try CardBill
            .filter(Column("accountID") == card && Column("state") == CardBill.State.confirmed.rawValue)
            .order(Column("dueAt").desc)
            .fetchAll(db)
        guard !bills.isEmpty else { return [] }
        // A late payment moves from bill to bill, but never past one whose first
        // day is known.
        if onlyNewest, let known = bills.firstIndex(where: { $0.issuedAt != nil }) { bills = Array(bills[...known]) }
        let digits = try numbers(of: card, db)
        func status(_ bill: CardBill, _ payments: [EntryRow], before end: Date) throws -> BillStatus {
            BillStatus(bill: bill, payments: payments, paid: try Money.sum(payments.map(\.entry.amount.magnitude)), paidBefore: end)
        }
        var statuses = try bills.enumerated().map { index, bill in
            let end = index == 0 ? bill.dueAt + 60 * 86_400 : bills[index - 1].paidFrom
            return try status(bill, repayments(of: bill, before: end, digits: digits, db), before: end)
        }
        // Where only the due date is known, the first day to pay is a guess. Exactly
        // what the bill before still asks for was for that one, and came late.
        for index in statuses.indices.dropLast().reversed() where statuses[index].bill.issuedAt == nil {
            let bill = statuses[index], older = statuses[index + 1]
            guard !older.isPaid, older.remaining != bill.bill.total,
                  let late = bill.payments.last(where: { $0.entry.amount.magnitude == older.remaining }) else { continue }
            statuses[index] = try status(bill.bill, bill.payments.filter { $0.id != late.id }, before: bill.paidBefore)
            statuses[index + 1] = try status(older.bill, [late] + older.payments, before: older.paidBefore)
        }
        return statuses
    }

    /// The bills with nothing left to pay, on any card.
    static func paidBills(_ db: Database) throws -> Set<CardBill.ID> {
        let cards = try Account.filter(Column("kind") == Account.Kind.creditCard.rawValue).fetchAll(db)
        return Set(try cards.flatMap { try billStatuses(of: $0.id, db) }.filter(\.isPaid).map(\.id))
    }

    /// Money that reached this card, or left a bank for it, while the bill was open.
    /// A payment known from both sides is one entry here: the card's, unless only
    /// the bank's is certain.
    private static func repayments(of bill: CardBill, before end: Date, digits: Set<String>, _ db: Database) throws -> [EntryRow] {
        guard let card = bill.accountID, bill.paidFrom < end else { return [] }
        let payments = try rows(db, where: """
            e.kind = 'cardRepayment' AND e.currencyCode = 'INR' AND e.lifecycle IN ('confirmed', 'posted')
            AND e.occurredAt >= \(bill.paidFrom) AND e.occurredAt < \(end)
            AND (e.accountID = \(card) AND e.amountMinor > 0 OR e.amountMinor < 0 AND NOT EXISTS (
                SELECT 1 FROM entryLink l JOIN ledgerEntry c ON c.id = l.toEntryID
                WHERE l.kind = 'transferCounterpart' AND l.fromEntryID = e.id AND c.lifecycle IN ('confirmed', 'posted')
            ))
            """).filter { row in
                guard row.entry.amountMinor < 0 else { return true }
                if let paid = try Account.ID.fetchOne(db, sql: """
                    SELECT c.accountID FROM entryLink l JOIN ledgerEntry c ON c.id = l.toEntryID
                    WHERE l.kind = 'transferCounterpart' AND l.fromEntryID = ?
                    """, arguments: [row.id]) { return paid == card }
                let named = try numbersPaid(by: row.id, db)
                // The bank printed which card it paid.
                guard named.isEmpty else { return !digits.isDisjoint(with: named) }
                // Or the user said it paid a card, and only this bill asks for that much.
                guard -row.entry.amountMinor == bill.totalMinor else { return false }
                return try CardBill
                    .filter(Column("state") == CardBill.State.confirmed.rawValue && Column("totalMinor") == bill.totalMinor)
                    .filter(Column("accountID") != card && Column("dueAt") >= row.entry.occurredAt - 10 * 86_400)
                    .isEmpty(db)
            }
        // Two that may be one count once until the user has said which it is.
        let ids = payments.map(\.id)
        let doubles = try SQLRequest<EntryLink>(literal: """
            SELECT l.* FROM entryLink l WHERE \(sql: isOpenDuplicate) AND l.fromEntryID IN \(ids) AND l.toEntryID IN \(ids)
            """).fetchAll(db)
        return payments.filter { payment in !doubles.contains { max($0.fromEntryID.rawValue, $0.toEntryID.rawValue) == payment.id.rawValue } }
    }

    private static let paidNumber = Pattern("card\\b.*?(?<number>\\d{4})$")
    /// "CreditCard Payment XX 0000"
    static func numbersPaid(by bank: LedgerEntry.ID, _ db: Database) throws -> [String] {
        try evidence(db, for: bank).compactMap { paidNumber.matches(in: $0.merchantText).first?["number"] }
    }

    /// The last digits a bank uses for this card: its own, and those the user said
    /// belong to it.
    static func numbers(of card: Account.ID, _ db: Database) throws -> Set<String> {
        let own = try Account.fetchOne(db, key: card)?.lastFour
        let answered = try AccountBinding
            .filter(Column("accountID") == card && Column("instrument") == AccountHint.Instrument.card.rawValue)
            .fetchAll(db).map(\.digits)
        return Set([own].compactMap(\.self) + answered).filter { !$0.isEmpty }
    }

    /// The one card in use a bill's digits fit. Two digits are enough to suggest
    /// it, because the user sees the card before anything is saved.
    static func billedCard(for hint: AccountHint, _ db: Database) throws -> Account.ID? {
        guard hint.digits.count >= 2 else { return nil }
        // What the user said about these very digits comes first.
        let answered = Set(try AccountBinding
            .filter(Column("issuer") == hint.issuer.rawValue && Column("instrument") == AccountHint.Instrument.card.rawValue)
            .filter(Column("digits") == hint.digits)
            .fetchAll(db).map(\.accountID))
        if answered.count == 1, let card = answered.first, try cardsInUse(db).contains(where: { $0.id == card }) { return card }
        let fitting = try cardsInUse(db).filter { $0.issuer == hint.issuer }.filter { card in
            try numbers(of: card.id, db).contains { $0.hasSuffix(hint.digits) }
        }
        return fitting.count == 1 ? fitting[0].id : nil
    }

    /// Keeps what an email said about a bill until the user has seen it. The
    /// statement and its reminder make one bill.
    static func record(_ notice: BillNotice, now: Date, _ db: Database) throws {
        let item: [String: any DatabaseValueConvertible] = [
            "source": notice.source.rawValue, "sourceScope": notice.sourceScope, "sourceItemID": notice.sourceItemID,
        ]
        if let known = try SourceItem.fetchOne(db, key: item), known.outcome == billOutcome { return }
        let card = try billedCard(for: notice.hint, db)
        let sameDay = CardBill.filter(Column("dueAt") == notice.dueAt)
        let existing = if let card {
            try sameDay.filter(Column("accountID") == card).fetchOne(db)
        } else {
            try sameDay.filter(Column("accountID") == nil && Column("issuer") == notice.hint.issuer.rawValue)
                .filter(Column("digits") == notice.hint.digits).fetchOne(db)
        }
        var bill = existing ?? CardBill(
            id: .make(), accountID: card, issuer: notice.hint.issuer, digits: notice.hint.digits, totalMinor: notice.total.minorUnits,
            minimumMinor: notice.minimum?.minorUnits, dueAt: notice.dueAt, issuedAt: notice.issuedAt, state: .proposed,
            updatedAt: notice.receivedAt
        )
        if existing != nil {
            // What the user agreed to stays as it is.
            if bill.state == .proposed, notice.receivedAt >= bill.updatedAt {
                bill.totalMinor = notice.total.minorUnits
                bill.minimumMinor = notice.minimum?.minorUnits ?? bill.minimumMinor
                bill.updatedAt = notice.receivedAt
            }
            bill.issuedAt = bill.issuedAt ?? notice.issuedAt
        }
        try bill.save(db)
        try CardBillSource(source: notice.source, sourceScope: notice.sourceScope, sourceItemID: notice.sourceItemID, billID: bill.id).save(db)
        try SourceItem(
            source: notice.source, sourceScope: notice.sourceScope, sourceItemID: notice.sourceItemID, outcome: billOutcome,
            parserVersion: notice.parserVersion, processedAt: now
        ).save(db)
    }

    static let billOutcome = "bill"

    /// Gives bills whose card has become known to that card.
    static func assignBills(_ db: Database) throws {
        for var bill in try CardBill.filter(Column("accountID") == nil).order(Column("updatedAt"), Column("id")).fetchAll(db) {
            guard let hint = bill.hint, let card = try billedCard(for: hint, db) else { continue }
            guard try !join(bill, withOneOf: card, db) else { continue }
            bill.accountID = card
            try bill.update(db)
        }
    }

    /// There is one bill per card and due date. Returns whether the card had it.
    private static func join(_ bill: CardBill, withOneOf card: Account.ID, _ db: Database) throws -> Bool {
        guard let twin = try CardBill.filter(Column("accountID") == card && Column("dueAt") == bill.dueAt && Column("id") != bill.id).fetchOne(db)
        else { return false }
        try db.execute(sql: "UPDATE cardBillSource SET billID = ? WHERE billID = ?", arguments: [twin.id, bill.id])
        try CardBill.deleteOne(db, key: bill.id)
        return true
    }

    /// Saves a bill the user typed, or one from an email they looked at. Others
    /// from the same card can be agreed to with it.
    public func saveBill(
        _ draft: BillDraft, replacing id: CardBill.ID? = nil, alongWith others: [CardBill.ID] = [], now: Date = .now
    ) async throws -> LedgerUndo {
        try Self.validate(amount: draft.total)
        if let minimum = draft.minimum {
            guard minimum.currencyCode == "INR", !minimum.isNegative, minimum.minorUnits <= draft.total.minorUnits else {
                throw LedgerError.minimumAboveBill
            }
        }
        return try await mutate(scope: { _ in UndoScope(entryIDs: [], includesCards: true) }) { db in
            guard try Account.fetchOne(db, key: draft.accountID)?.kind == .creditCard else { throw LedgerError.repaymentNeedsCard }
            var bill = try id.flatMap { try CardBill.fetchOne(db, key: $0) } ?? CardBill(
                id: .make(), accountID: nil, issuer: nil, digits: nil, totalMinor: 1, minimumMinor: nil, dueAt: draft.dueAt,
                issuedAt: nil, state: .confirmed, updatedAt: now
            )
            let hint = bill.hint, suggested = bill.accountID
            // The newer word on the same card and day is the user's.
            if let twin = try CardBill
                .filter(Column("accountID") == draft.accountID && Column("dueAt") == draft.dueAt && Column("id") != bill.id).fetchOne(db) {
                try bill.save(db)
                try db.execute(sql: "UPDATE cardBillSource SET billID = ? WHERE billID = ?", arguments: [bill.id, twin.id])
                try twin.delete(db)
            }
            bill.accountID = draft.accountID
            bill.totalMinor = draft.total.minorUnits
            bill.minimumMinor = draft.minimum?.minorUnits
            bill.dueAt = draft.dueAt
            bill.issuedAt = draft.issuedAt
            bill.state = .confirmed
            bill.updatedAt = now
            bill.putAwayAt = nil
            try bill.save(db)

            // Which card these digits mean won't be asked again. A card's own number is
            // no guess to correct. Payments that wait for the same answer keep waiting:
            // undoing a bill can't take them back.
            let isOwnNumber = try suggested.flatMap { try Account.fetchOne(db, key: $0) }.map { $0.lastFour == hint?.digits } ?? false
            if let hint, !hint.digits.isEmpty, !isOwnNumber,
               try Self.billedCard(for: hint, db) != draft.accountID {
                for origin in try CardBillSource.filter(Column("billID") == bill.id).fetchAll(db) {
                    try AccountBinding(
                        source: origin.source, sourceScope: origin.sourceScope, issuer: hint.issuer, instrument: hint.instrument,
                        digits: hint.digits, accountID: draft.accountID, createdAt: now
                    ).save(db)
                }
                try Self.assignBills(db)
            }
            for other in others where other != bill.id {
                guard var earlier = try CardBill.fetchOne(db, key: other), earlier.state == .proposed else { continue }
                if earlier.accountID != draft.accountID, try Self.join(earlier, withOneOf: draft.accountID, db) { continue }
                earlier.accountID = draft.accountID
                earlier.state = .confirmed
                earlier.updatedAt = now
                try earlier.update(db)
            }
        }
    }

    /// Drops bills for good: the next email about one of them won't bring it back.
    public func dismissBills(_ ids: [CardBill.ID], now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], includesCards: true) }) { db in
            for id in ids {
                guard var bill = try CardBill.fetchOne(db, key: id) else { continue }
                bill.state = .dismissed
                bill.updatedAt = now
                try bill.update(db)
            }
        }
    }

    /// Takes an overdue bill off Money. It is still unpaid, and its card says so.
    public func putAwayBill(_ id: CardBill.ID, now: Date = .now) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], includesCards: true) }) { db in
            guard var bill = try CardBill.fetchOne(db, key: id) else { return }
            bill.putAwayAt = now
            // Not `updatedAt`: from that day on a payment counts for the bill.
            try bill.update(db)
        }
    }

    static func billProposals(_ db: Database) throws -> [ReviewItem] {
        let waiting = try CardBill
            .filter(Column("state") == CardBill.State.proposed.rawValue)
            .order(Column("dueAt").desc, Column("id"))
            .fetchAll(db)
        return try Dictionary(grouping: waiting) { [$0.accountID?.rawValue, $0.accountID == nil ? $0.issuer?.rawValue : nil, $0.accountID == nil ? $0.digits : nil] }
            .values.compactMap { bills in
                let card = try bills[0].accountID.flatMap { try Account.fetchOne(db, key: $0) }
                return card?.isArchived == true ? nil : .cardBill(BillProposal(bill: bills[0], card: card, earlier: Array(bills.dropFirst())))
            }
    }

    // MARK: - Limits

    /// Sets one limit for all these cards together. Pass `nil` to forget it.
    /// `others` were in the same question, and the user said it isn't theirs.
    public func setCreditLimit(
        _ amount: Money?, for cards: Set<Account.ID>, insteadOf proposed: Money? = nil, leavingOut others: Set<Account.ID> = [],
        now: Date = .now
    ) async throws -> LedgerUndo {
        if let amount { try Self.validate(amount: amount) }
        return try await mutate(scope: { _ in UndoScope(entryIDs: [], includesCards: true) }) { db in
            for id in cards {
                guard try Account.fetchOne(db, key: id)?.kind == .creditCard else { throw LedgerError.repaymentNeedsCard }
                try CreditLimitCard.deleteOne(db, key: id)
                // The user's own number stands until the bank prints yet another.
                if let proposed, proposed != amount { try RefusedLimit(accountID: id, amountMinor: proposed.minorUnits).save(db) }
                if let amount { try RefusedLimit.filter(Column("accountID") == id && Column("amountMinor") == amount.minorUnits).deleteAll(db) }
            }
            if let proposed {
                for id in others.subtracting(cards) { try RefusedLimit(accountID: id, amountMinor: proposed.minorUnits).save(db) }
            }
            if let amount, !cards.isEmpty {
                let limit = CreditLimit(id: .make(), amountMinor: amount.minorUnits, origin: amount == proposed ? .bank : .user, confirmedAt: now)
                try limit.insert(db)
                for id in cards { try CreditLimitCard(accountID: id, limitID: limit.id).insert(db) }
            }
            try Self.dropUnusedLimits(db)
        }
    }

    /// Keeps the limit as it is, and doesn't ask about this one again.
    public func refuseLimit(_ amount: Money, for cards: Set<Account.ID>) async throws -> LedgerUndo {
        try await mutate(scope: { _ in UndoScope(entryIDs: [], includesCards: true) }) { db in
            for id in cards { try RefusedLimit(accountID: id, amountMinor: amount.minorUnits).save(db) }
        }
    }

    static func dropUnusedLimits(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM creditLimit WHERE id NOT IN (SELECT limitID FROM creditLimitCard)")
    }

    /// The first limit a bank prints for a card, and every other one after it.
    static func limitProposals(_ db: Database) throws -> [ReviewItem] {
        // Axis prints one limit for all of its cards, and says so.
        var groups: [[Account]] = []
        for card in try cardsInUse(db) {
            if card.issuer == .axis, let index = groups.firstIndex(where: { $0[0].issuer == .axis }) {
                groups[index].append(card)
            } else {
                groups.append([card])
            }
        }
        return try groups.compactMap { cards in
            let ids = cards.map(\.id)
            guard let latest = try latestFigures(of: ids, needsWholeLimit: true, db), let amount = latest.figures.wholeLimit,
                  !amount.isZero, try RefusedLimit.filter(ids.contains(Column("accountID")) && Column("amountMinor") == amount.minorUnits).isEmpty(db)
            else { return nil }
            let known = try cards.map { try standing(of: $0, db).limit?.amount }
            guard known.contains(where: { $0 != amount }) else { return nil }
            return .cardLimit(LimitProposal(
                account: cards[0], cards: cards, amount: amount, current: known.compactMap(\.self).first,
                figures: latest.figures, seenAt: latest.seenAt
            ))
        }
    }

    // MARK: - What came with a payment

    /// Keeps the figures an alert printed, also when the payment itself was already
    /// here: an earlier version of Daijin read past them.
    static func keepFigures(of candidate: ObservationCandidate, _ db: Database) throws {
        guard candidate.accountHint?.instrument == .card, candidate.source == .email || candidate.source == .sms else { return }
        try CardSnapshot(candidate).save(db)
    }

    /// The latest alert of each card, where none has been read for its limit yet.
    static func alertsWithoutFigures(source: PaymentObservation.Source, scope: String, _ db: Database) throws -> [String] {
        try Row.fetchAll(db, sql: """
            SELECT o.sourceItemID, MAX(o.eventAt) FROM observation o
            JOIN ledgerEntry e ON e.id = o.entryID JOIN account a ON a.id = e.accountID
            WHERE o.source = ? AND o.sourceScope = ? AND a.kind = 'creditCard' AND NOT EXISTS (
                SELECT 1 FROM cardSnapshot s
                JOIN observation p ON p.source = s.source AND p.sourceScope = s.sourceScope AND p.sourceItemID = s.sourceItemID
                JOIN ledgerEntry q ON q.id = p.entryID WHERE q.accountID = a.id
            )
            GROUP BY a.id
            """, arguments: [source.rawValue, scope]).map { $0["sourceItemID"] }
    }
}

/// Everything kept about cards. Few rows, so an undo holds all of them.
struct CardCapture: Equatable, Sendable {
    var limits: [CreditLimit]
    var limitCards: [CreditLimitCard]
    var refused: [RefusedLimit]
    var bills: [CardBill]
    var sources: [CardBillSource]
    var bindings: [AccountBinding]

    init(_ db: Database) throws {
        limits = try CreditLimit.order(Column("id")).fetchAll(db)
        limitCards = try CreditLimitCard.order(Column("accountID")).fetchAll(db)
        refused = try RefusedLimit.order(Column("accountID"), Column("amountMinor")).fetchAll(db)
        bills = try CardBill.order(Column("id")).fetchAll(db)
        sources = try CardBillSource.order(Column("source"), Column("sourceScope"), Column("sourceItemID")).fetchAll(db)
        bindings = try AccountBinding
            .order(Column("source"), Column("sourceScope"), Column("issuer"), Column("instrument"), Column("digits")).fetchAll(db)
    }

    func restore(_ db: Database) throws {
        for table in ["accountBinding", "cardBillSource", "cardBill", "refusedLimit", "creditLimitCard", "creditLimit"] {
            try db.execute(sql: "DELETE FROM \(table)")
        }
        for limit in limits { try limit.insert(db) }
        for card in limitCards { try card.insert(db) }
        for limit in refused { try limit.insert(db) }
        for bill in bills { try bill.insert(db) }
        for source in sources { try source.insert(db) }
        for binding in bindings { try binding.insert(db) }
    }
}
