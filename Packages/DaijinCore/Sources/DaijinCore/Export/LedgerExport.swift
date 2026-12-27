import Foundation
import GRDB

/// A complete, readable copy of one ledger. Amounts are integer paise.
public struct LedgerExport: Codable, Equatable, Sendable {
    public var formatVersion = 1
    public var ledger: LedgerKind
    public var exportedAt: Date
    public var weeklyLimitMinor: Int64?
    public var categoryTargets: [CategoryTarget]
    public var monthlyBudgets: [MonthlyBudget]
    public var accounts: [Account]
    public var categories: [SpendingCategory]
    public var entries: [LedgerEntry]
    public var observations: [PaymentObservation]
    public var links: [EntryLink]
    public var overrides: [EntryOverride]
    public var merchantRules: [MerchantRule]
    public var payeeRules: [PayeeRule]
    /// Payments still waiting to be told which account they belong to.
    public var heldPayments: [ObservationCandidate]
    /// Payments still waiting for their amount.
    public var drafts: [PaymentDraft]
    /// The statements the ledger was checked against.
    public var statements: [StatementImport]
    public var creditLimits: [CreditLimit]
    /// Which cards each of those covers.
    public var creditLimitCards: [Account.ID: CreditLimit.ID]
    public var cardBills: [CardBill]
    /// Which entry paid for which visit. The visits are in the journal's own file.
    public var visitLinks: [VisitLink]
    public var notVisits: [NotVisit]
    public var shopsWithoutVisits: [ShopWithoutVisits]
    /// What is remembered of deleted payments, for 30 days, so they stay deleted.
    public var deletedPayments: [DeletedPayment]

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// One line per entry, for a spreadsheet.
    public func csvData(calendar: Calendar) -> Data {
        let accountNames = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let dateStyle = Date.ISO8601FormatStyle(timeZone: calendar.timeZone)
            .year().month().day()
            .dateSeparator(.dash)
            .time(includingFractionalSeconds: false)
            .timeSeparator(.colon)

        var lines = ["Date,Merchant,Amount,Currency,Type,Status,Category,Account,Paid with,Note"]
        for entry in entries.sorted(by: { ($0.occurredAt, $0.id.rawValue) < ($1.occurredAt, $1.id.rawValue) }) {
            lines.append([
                entry.occurredAt.formatted(dateStyle),
                Self.csvText(entry.merchantName),
                entry.amount.plainDecimal,
                entry.currencyCode,
                entry.kind.rawValue,
                entry.lifecycle.rawValue,
                Self.csvText(entry.categoryID.flatMap { categoryNames[$0] } ?? ""),
                Self.csvText(accountNames[entry.accountID] ?? ""),
                entry.paymentMethod.rawValue,
                Self.csvText(entry.note),
            ].joined(separator: ","))
        }
        // The byte-order mark makes Excel and Numbers read ₹ and Indian scripts correctly.
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    /// Quotes text, and stops a merchant name from running as a spreadsheet formula.
    static func csvText(_ text: String) -> String {
        let isFormula = text.first.map { "=+-@\t\r".contains($0) } ?? false
        return "\"" + (isFormula ? "'" : "") + text.replacing("\"", with: "\"\"") + "\""
    }
}

extension LedgerStore {
    public func export(now: Date = .now) async throws -> LedgerExport {
        try await writer.read { db in
            LedgerExport(
                ledger: self.kind,
                exportedAt: now,
                weeklyLimitMinor: try Self.weeklyLimit(db)?.minorUnits,
                categoryTargets: try CategoryTarget.order(Column("categoryID")).fetchAll(db),
                monthlyBudgets: try MonthlyBudget.order(Column("firstMonth")).fetchAll(db),
                accounts: try Account.order(Column("id")).fetchAll(db),
                categories: try SpendingCategory.order(Column("sortOrder")).fetchAll(db),
                entries: try LedgerEntry.order(Column("occurredAt"), Column("id")).fetchAll(db),
                observations: try PaymentObservation.order(Column("receivedAt"), Column("id")).fetchAll(db),
                links: try EntryLink.order(Column("id")).fetchAll(db),
                overrides: try EntryOverride.order(Column("entryID"), Column("field")).fetchAll(db),
                merchantRules: try MerchantRule.order(Column("merchantKey")).fetchAll(db),
                payeeRules: try PayeeRule.order(Column("payeeKey")).fetchAll(db),
                heldPayments: try HeldObservation.order(Column("sourceItemID")).fetchAll(db).map(\.candidate),
                drafts: try PaymentDraft.order(Column("eventAt"), Column("sourceItemID")).fetchAll(db),
                statements: try StatementImport.order(Column("importedAt"), Column("id")).fetchAll(db),
                creditLimits: try CreditLimit.order(Column("id")).fetchAll(db),
                creditLimitCards: Dictionary(uniqueKeysWithValues: try CreditLimitCard.fetchAll(db).map { ($0.accountID, $0.limitID) }),
                cardBills: try CardBill.order(Column("dueAt"), Column("id")).fetchAll(db),
                visitLinks: try VisitLink.order(Column("visitID")).fetchAll(db),
                notVisits: try NotVisit.order(Column("entryID")).fetchAll(db),
                shopsWithoutVisits: try ShopWithoutVisits.order(Column("merchantKey")).fetchAll(db),
                deletedPayments: try DeletedPayment.order(Column("deletedAt"), Column("source"), Column("sourceScope"), Column("sourceItemID")).fetchAll(db)
            )
        }
    }
}
