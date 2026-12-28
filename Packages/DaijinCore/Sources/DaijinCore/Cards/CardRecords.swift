import Foundation
import GRDB

/// What a bank printed about a card beside one payment, in its own words at that
/// moment. Never worked out from purchases.
public struct CardFigures: Hashable, Codable, Sendable {
    public var availableMinor: Int64?
    public var limitMinor: Int64?
    /// Owed at that moment, which is not the bill.
    public var owedMinor: Int64?

    public init(availableMinor: Int64? = nil, limitMinor: Int64? = nil, owedMinor: Int64? = nil) {
        self.availableMinor = availableMinor
        self.limitMinor = limitMinor
        self.owedMinor = owedMinor
    }

    /// The whole limit: printed, or what is left and what is owed together. A bank
    /// that prints only those two leaves nothing else out.
    public var wholeLimit: Money? {
        if let limitMinor { return .inr(paise: limitMinor) }
        guard let availableMinor, let owedMinor, availableMinor >= 0, owedMinor >= 0 else { return nil }
        return .inr(paise: availableMinor + owedMinor)
    }

    /// How much of the limit was used. `limit` helps where only the rest is printed.
    func used(of limit: Money?) -> Money? {
        if let owedMinor { return .inr(paise: owedMinor) }
        guard let availableMinor, let whole = limitMinor ?? limit?.minorUnits, whole >= availableMinor else { return nil }
        return .inr(paise: whole - availableMinor)
    }
}

/// `CardFigures` stored beside the evidence they came with. They are found through
/// that evidence, so removing or doubting it does the same to them.
struct CardSnapshot: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "cardSnapshot"

    var source: PaymentObservation.Source
    var sourceScope: String
    var sourceItemID: String
    var availableMinor: Int64?
    var limitMinor: Int64?
    var owedMinor: Int64?

    init(source: PaymentObservation.Source, scope: String, item: String, figures: CardFigures?) {
        self.source = source
        sourceScope = scope
        sourceItemID = item
        availableMinor = figures?.availableMinor
        limitMinor = figures?.limitMinor
        owedMinor = figures?.owedMinor
    }

    /// Also when nothing was printed, so the same email isn't read for it again.
    init(_ candidate: ObservationCandidate) {
        self.init(source: candidate.source, scope: candidate.sourceScope, item: candidate.sourceItemID, figures: candidate.cardFigures)
    }

    var figures: CardFigures { CardFigures(availableMinor: availableMinor, limitMinor: limitMinor, owedMinor: owedMinor) }
}

/// A card bill as one email printed it. It waits in Review until the user agrees.
public struct BillNotice: Hashable, Codable, Sendable {
    public var source: PaymentObservation.Source
    public var sourceScope: String
    public var sourceItemID: String
    /// Some banks print only two digits here.
    public var hint: AccountHint
    public var total: Money
    public var minimum: Money?
    /// The start of that day in India.
    public var dueAt: Date
    /// The day the statement was sent. `nil` when this is only a reminder.
    public var issuedAt: Date?
    public var receivedAt: Date
    public var parserVersion: String
}

/// One statement's bill for one card.
public struct CardBill: Identifiable, Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public typealias ID = RecordID<CardBill>
    public static let databaseTableName = "cardBill"

    public enum State: String, Codable, Sendable {
        /// Read from an email, and not agreed to yet.
        case proposed
        case confirmed
        /// Kept so that the next email about it doesn't ask again.
        case dismissed
    }

    public let id: ID
    /// `nil` until the user says which card it is.
    public var accountID: Account.ID?
    var issuer: Account.Issuer?
    var digits: String?
    public var totalMinor: Int64
    public var minimumMinor: Int64?
    public var dueAt: Date
    public var issuedAt: Date?
    public var state: State
    /// When the email that said so was sent, or the user did.
    public var updatedAt: Date
    /// Overdue, and the user doesn't want to see it on Money any more. It stays
    /// on its card's page, where it can still be paid.
    public var putAwayAt: Date?

    public var total: Money { .inr(paise: totalMinor) }
    public var minimum: Money? { minimumMinor.map(Money.inr(paise:)) }
    public var hint: AccountHint? {
        issuer.map { AccountHint(issuer: $0, instrument: .card, digits: digits ?? "") }
    }

    /// From here on a payment is for this bill. Bills are due about three weeks
    /// after they are made, and the one before was due a month earlier. One that is
    /// already here can be paid, whatever its days say.
    var paidFrom: Date { min(issuedAt ?? dueAt - 25 * 86_400, BankDate.calendar.startOfDay(for: updatedAt)) }
}

/// The emails behind a bill.
struct CardBillSource: Hashable, Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "cardBillSource"

    var source: PaymentObservation.Source
    var sourceScope: String
    var sourceItemID: String
    var billID: CardBill.ID
}

/// What the user agreed a card, or several of one bank together, may owe.
public struct CreditLimit: Identifiable, Hashable, Codable, Sendable, FetchableRecord, PersistableRecord {
    public typealias ID = RecordID<CreditLimit>
    public static let databaseTableName = "creditLimit"

    public enum Origin: String, Codable, Sendable { case bank, user }

    public let id: ID
    public var amountMinor: Int64
    public var origin: Origin
    public var confirmedAt: Date

    public var amount: Money { .inr(paise: amountMinor) }
}

struct CreditLimitCard: Hashable, Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "creditLimitCard"

    var accountID: Account.ID
    var limitID: CreditLimit.ID
}

/// A limit the user said no to. Only another amount is worth asking about.
struct RefusedLimit: Hashable, Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "refusedLimit"

    var accountID: Account.ID
    var amountMinor: Int64
}

/// What a user types or corrects about a bill.
public struct BillDraft: Hashable, Sendable {
    public var accountID: Account.ID
    public var total: Money
    public var minimum: Money?
    public var dueAt: Date
    public var issuedAt: Date?

    /// Days are picked in the iPhone's time zone and kept as the bank's.
    public init(accountID: Account.ID, total: Money, minimum: Money?, due: Date, issued: Date?, calendar: Calendar) {
        self.accountID = accountID
        self.total = total
        self.minimum = minimum
        dueAt = Self.day(due, calendar)
        issuedAt = issued.map { Self.day($0, calendar) }
    }

    private static func day(_ date: Date, _ calendar: Calendar) -> Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return BankDate.date(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1) ?? date
    }
}

/// A bill and the payments made towards it. Whether it is paid is always worked
/// out from those, never stored.
public struct BillStatus: Identifiable, Hashable, Sendable {
    public var bill: CardBill
    /// Newest first.
    public var payments: [EntryRow]
    public var paid: Money
    /// From here on a payment is for another bill.
    var paidBefore = Date.distantFuture
    /// The card's next statement has come. The user may not have agreed to it yet,
    /// but didn't say no to it either.
    public internal(set) var hasNext = false

    public var id: CardBill.ID { bill.id }
    public var remaining: Money {
        let left = (try? bill.total.subtracting(paid)) ?? bill.total
        return left.isNegative ? .zero : left
    }
    public var isPaid: Bool { remaining.isZero }
    public var isPartlyPaid: Bool { !isPaid && !paid.isZero }

    /// When to record that this was paid, if the user only says that it was: now,
    /// or the day it was due where a payment now would be for another bill.
    public func paymentDate(now: Date) -> Date {
        guard now >= paidBefore else { return now }
        return min(bill.dueAt + 43_200, paidBefore - 1)
    }

    /// Below zero once the day has passed.
    public func daysLeft(now: Date) -> Int { BankDate.days(from: now, to: bill.dueAt) }

    /// Whether Money still names it. A bill whose day has passed goes when the
    /// user puts it away, or by itself when the next statement comes, which
    /// has what is left of it.
    public func isOnMoney(now: Date) -> Bool {
        guard !isPaid else { return false }
        return daysLeft(now: now) >= 0 || bill.putAwayAt == nil && !hasNext
    }
}

/// How one credit card stands today.
public struct CardStanding: Identifiable, Hashable, Sendable {
    public var account: Account
    /// `nil` until the user has agreed to one.
    public var limit: CreditLimit?
    /// The other cards the same limit covers.
    public var sharing: [Account.ID]
    /// The bank's latest word on the limit and when it said so. `nil` when it has
    /// said nothing that can be compared with the limit.
    public var used: Money?
    public var available: Money?
    public var seenAt: Date?
    /// The newest bill the user agreed to.
    public var bill: BillStatus?

    public var id: Account.ID { account.id }

    /// Between 0 and 1, for a bar. `nil` without a limit or the bank's figure.
    public var usedShare: Double? {
        guard let used, let limit, limit.amountMinor > 0 else { return nil }
        return min(max(Double(used.minorUnits) / Double(limit.amountMinor), 0), 1)
    }
}

/// Everything on a card's own page.
public struct CardReport: Sendable {
    public var standing: CardStanding
    /// Since the last statement, or this month where no statement day is known.
    public var cycle: DateInterval
    public var isStatementCycle: Bool
    public var total: SpendingTotal
    public var categories: [CategorySpending]
    /// Newest first.
    public var payments: [EntryRow]
    /// Bills before the newest one, newest first.
    public var earlierBills: [BillStatus]
}

/// Bills waiting for the user, one question per card.
public struct BillProposal: Hashable, Sendable {
    /// The newest.
    public var bill: CardBill
    /// `nil` when the number fits none or several.
    public var card: Account?
    /// Older ones from the same emails, newest first.
    public var earlier: [CardBill]
}

/// A limit the bank printed that the user hasn't agreed to.
public struct LimitProposal: Hashable, Sendable {
    public var account: Account
    /// Every card the bank counts towards it, this one included.
    public var cards: [Account]
    public var amount: Money
    public var current: Money?
    public var figures: CardFigures
    public var seenAt: Date
}
