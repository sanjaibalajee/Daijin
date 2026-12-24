import Foundation
import GRDB

/// Half a made-up year for an invented person. The same week always produces the
/// same rows, identifiers and totals: nothing here is random.
enum DemoLedger {
    static let axisCardID = Account.ID("demo.axis-card")
    static let hsbcCardID = Account.ID("demo.hsbc-card")
    static let hsbcSavingsID = Account.ID("demo.hsbc-savings")

    static let weeklyLimit = Money.inr(paise: 5_000_00)
    static let monthlyBudget = Money.inr(paise: 45_000_00)

    /// The demo's "now": 8:30 in the evening on the fifth day of a week, so
    /// there is always a full stretch of days to look at. Uses this week once
    /// that moment has passed, and last week before then.
    static func referenceDate(now: Date, calendar: Calendar) -> Date {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let thisWeek = moment(day: 4, 20, 30, weekStart: weekStart, calendar: calendar)
        guard thisWeek > now else { return thisWeek }
        return calendar.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
    }

    static func seedIfEmpty(_ store: LedgerStore, now: Date, calendar: Calendar) async throws {
        guard store.kind == .demo else { throw LedgerError.wrongLedgerKind }
        let reference = referenceDate(now: now, calendar: calendar)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: reference)?.start ?? reference

        try await store.writer.write { db in
            guard try LedgerEntry.fetchCount(db) == 0 else { return }
            try db.execute(
                sql: "UPDATE ledgerInfo SET referenceDate = ?, weeklyLimitMinor = ?",
                arguments: [reference, weeklyLimit.minorUnits]
            )
            try insertAccounts(db, weekStart: weekStart, calendar: calendar)
            for payment in payments {
                let first = payment.monthsBack.map { back in
                    let month = calendar.dateInterval(of: .month, for: reference)?.start ?? reference
                    return calendar.date(byAdding: .month, value: -back, to: month) ?? month
                }
                try insert(payment, at: moment(
                    day: payment.day, payment.hour, payment.minute, weekStart: first ?? weekStart, calendar: calendar
                ), db)
            }
            let start = moment(day: -120, 9, 0, weekStart: weekStart, calendar: calendar)
            try MonthlyBudget(
                firstMonth: MonthlyBudget.month(of: SpendingPeriod(.month, containing: start, calendar: calendar), calendar),
                amountMinor: monthlyBudget.minorUnits
            ).insert(db)
            try insertCards(db, weekStart: weekStart, calendar: calendar)
            for link in links + olderBillLinks {
                try EntryLink(
                    id: .init("demo.link.\(link.from)"),
                    kind: link.kind,
                    from: .init("demo.\(link.from)"),
                    to: .init("demo.\(link.to)"),
                    state: link.kind == .possibleDuplicate ? .open : .accepted,
                    createdAt: reference
                ).insert(db)
            }
        }
    }

    // MARK: - Inserting

    private static func insertAccounts(_ db: Database, weekStart: Date, calendar: Calendar) throws {
        let opened = moment(day: -180, 9, 0, weekStart: weekStart, calendar: calendar)
        try Account(
            id: axisCardID, name: "Axis Credit Card", kind: .creditCard, issuer: .axis, lastFour: "0027",
            openingBalance: .inr(paise: -12_500_00), createdAt: opened
        ).save(db)
        try Account(
            id: hsbcCardID, name: "HSBC Live", kind: .creditCard, issuer: .hsbc, lastFour: "0058", createdAt: opened + 1
        ).save(db)
        try Account(
            id: hsbcSavingsID, name: "HSBC Savings", kind: .bank, issuer: .hsbc, lastFour: "0043",
            openingBalance: .inr(paise: 86_400_00), createdAt: opened
        ).save(db)
    }

    /// Limits, what the bank last printed, and bills the invented person agreed to.
    /// None of it waits in Review.
    private static func insertCards(_ db: Database, weekStart: Date, calendar: Calendar) throws {
        for (card, limit, item, figures) in [
            (axisCardID, Int64(2_00_000_00), "swiggy-5.sms", CardFigures(availableMinor: 1_81_540_00, limitMinor: 2_00_000_00)),
            (hsbcCardID, 1_50_000_00, "m0-0.sms", CardFigures(availableMinor: 1_42_580_00, owedMinor: 7_420_00)),
        ] {
            let agreed = moment(day: -100, 9, 0, weekStart: weekStart, calendar: calendar)
            let id = CreditLimit.ID("\(card.rawValue).limit")
            try CreditLimit(id: id, amountMinor: limit, origin: .bank, confirmedAt: agreed).insert(db)
            try CreditLimitCard(accountID: card, limitID: id).insert(db)
            try CardSnapshot(source: .sms, scope: "demo", item: item, figures: figures).insert(db)
        }
        for bill in bills {
            let day = { moment(day: $0, 12, 0, weekStart: weekStart, calendar: calendar) }
            let draft = BillDraft(
                accountID: bill.card, total: .inr(paise: bill.total), minimum: .inr(paise: bill.minimum), due: day(bill.due), issued: day(bill.issued),
                calendar: calendar
            )
            try CardBill(
                id: .init("demo.bill.\(bill.card.rawValue).\(-bill.issued)"), accountID: draft.accountID, totalMinor: bill.total,
                minimumMinor: bill.minimum, dueAt: draft.dueAt, issuedAt: draft.issuedAt, state: .confirmed, updatedAt: day(bill.issued)
            ).insert(db)
        }
    }

    private static func insert(_ payment: Payment, at occurredAt: Date, _ db: Database) throws {
        let merchant = MerchantIdentity(name: payment.merchant)
        let isCategorizable = payment.kind.isCategorizable
        let categoryID = isCategorizable ? (payment.category ?? merchant.knownCategoryID) : nil
        let id = LedgerEntry.ID("demo.\(payment.id)")

        try LedgerEntry(
            id: id,
            accountID: payment.account,
            kind: payment.kind,
            lifecycle: payment.lifecycle,
            amount: .inr(paise: payment.paise),
            merchantName: payment.merchant,
            merchantKey: payment.kind.isMovement ? "" : merchant.key,
            categoryID: categoryID,
            categorySource: categoryID == nil ? nil : (payment.category == nil ? .alias : .explicit),
            paymentMethod: payment.method,
            note: payment.note,
            occurredAt: occurredAt,
            postedAt: payment.lifecycle == .posted ? occurredAt : nil,
            createdAt: occurredAt,
            isSample: true
        ).insert(db)
        if payment.category != nil {
            try EntryOverride(entryID: id, field: .category, createdAt: occurredAt).insert(db)
        }

        for (index, evidence) in payment.evidence.enumerated() {
            try PaymentObservation(
                id: .init("demo.\(payment.id).\(evidence.source.rawValue)"),
                entryID: id,
                source: evidence.source,
                transport: evidence.transport,
                sourceScope: "demo",
                sourceItemID: "\(payment.id).\(evidence.source.rawValue)",
                reference: evidence.reference.map { ($0, "DEMO\(payment.id.uppercased())") },
                amount: .inr(paise: payment.paise),
                merchantText: payment.merchant,
                status: evidence.status(for: payment.lifecycle),
                eventAt: occurredAt,
                receivedAt: occurredAt + evidence.delay,
                parserVersion: "demo-1",
                matchReason: index == 0 ? evidence.firstReason : evidence.reason
            ).insert(db)
        }
    }

    private static func moment(day: Int, _ hour: Int, _ minute: Int, weekStart: Date, calendar: Calendar) -> Date {
        let date = calendar.date(byAdding: .day, value: day, to: weekStart) ?? weekStart
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    // MARK: - Shapes

    struct Payment: Sendable {
        var id: String
        /// Days from the start of the demo's current week.
        var day: Int
        /// Instead, the first of a month: 0 for the demo's current one.
        var monthsBack: Int?
        var hour: Int
        var minute: Int
        var merchant: String
        var paise: Int64
        var account: Account.ID
        var method: LedgerEntry.PaymentMethod
        var kind: LedgerEntry.Kind = .purchase
        var lifecycle: LedgerEntry.Lifecycle = .confirmed
        var category: SpendingCategory.ID?
        var note = ""
        var evidence: [Evidence]
    }

    enum Evidence: Sendable {
        case tap, sms, email, statement, manual

        var source: PaymentObservation.Source {
            switch self {
            case .tap: .wallet
            case .sms: .sms
            case .email: .email
            case .statement: .statement
            case .manual: .manual
            }
        }

        var transport: PaymentObservation.Transport {
            switch self {
            case .tap, .sms: .shortcut
            case .email: .gmail
            case .statement: .file
            case .manual: .inApp
            }
        }

        var reference: PaymentObservation.ReferenceKind? {
            switch self {
            case .sms, .email: .bankReference
            case .tap, .statement, .manual: nil
            }
        }

        var delay: TimeInterval {
            switch self {
            case .manual: 0
            case .tap: 2
            case .sms: 9
            case .email: 48
            case .statement: 86_400
            }
        }

        var firstReason: String {
            switch self {
            case .manual: "You added this"
            default: "First sign of this payment"
            }
        }

        var reason: String {
            switch self {
            case .tap: "Same card, amount and shop, seconds apart"
            case .sms: "Same card, amount and shop, seconds apart"
            case .email: "Same bank reference as the SMS"
            case .statement: "Same card, amount and date on the statement"
            case .manual: "You added this"
            }
        }

        func status(for lifecycle: LedgerEntry.Lifecycle) -> LedgerEntry.Lifecycle {
            switch (lifecycle, self) {
            case (.failed, _), (.scheduled, _): lifecycle
            case (_, .tap): .provisional
            case (_, .statement): .posted
            default: .confirmed
            }
        }
    }

    private static let links: [(kind: EntryLink.Kind, from: String, to: String)] = [
        (.transferCounterpart, "bill-bank", "bill-card"),
        (.transferCounterpart, "atm-bank", "atm-cash"),
        (.refundOf, "myntra-refund", "myntra"),
        (.possibleDuplicate, "tokai-tap", "tokai-alert"),
    ]
}
