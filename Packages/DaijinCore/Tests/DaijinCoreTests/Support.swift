import Foundation
@testable import DaijinCore

/// Fixed calendar and clock, so no test depends on the machine running it.
enum Fixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        calendar.locale = Locale(identifier: "en_IN")
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Wednesday 16 December 2026, 18:00 in India. The week starts on the 14th.
    static let now = date(16, 18)

    static func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    static let week = calendar.dateInterval(of: .weekOfYear, for: now)!

    static let card = Account(
        id: .init("card"), name: "Axis card", kind: .creditCard, issuer: .axis, createdAt: date(1, month: 11)
    )
    static let bank = Account(
        id: .init("bank"), name: "HSBC savings", kind: .bank, issuer: .hsbc, createdAt: date(1, month: 11)
    )
}

extension LedgerStore {
    /// An in-memory ledger with a card, a bank account and cash.
    static func fixture(kind: LedgerKind = .personal) async throws -> LedgerStore {
        let store = try LedgerStore.inMemory(kind: kind, now: Fixture.now)
        try await store.saveAccount(Fixture.card)
        try await store.saveAccount(Fixture.bank)
        return store
    }

    /// Adds through the public API, as the app does.
    @discardableResult
    func add(
        _ kind: LedgerEntry.Kind = .purchase,
        paise: Int64,
        merchant: String = "Corner shop",
        category: SpendingCategory.ID? = nil,
        account: Account.ID = Fixture.card.id,
        counterpart: Account.ID? = nil,
        at date: Date = Fixture.date(15)
    ) async throws -> LedgerEntry.ID {
        try await add(EntryDraft(
            kind: kind,
            amount: .inr(paise: paise),
            merchantName: merchant,
            categoryID: category,
            accountID: account,
            counterpartAccountID: counterpart,
            paymentMethod: .card,
            occurredAt: date
        ), now: Fixture.now).entryID
    }

    /// Writes an entry in a state only an external source could produce.
    @discardableResult
    func insertRaw(
        _ kind: LedgerEntry.Kind = .purchase,
        _ lifecycle: LedgerEntry.Lifecycle,
        amount: Money,
        merchant: String = "Corner shop",
        account: Account.ID = Fixture.card.id,
        at date: Date = Fixture.date(15)
    ) async throws -> LedgerEntry.ID {
        let entry = LedgerEntry(
            accountID: account,
            kind: kind,
            lifecycle: lifecycle,
            amount: amount,
            merchantName: merchant,
            merchantKey: MerchantIdentity(name: merchant).key,
            paymentMethod: .card,
            occurredAt: date,
            createdAt: date
        )
        try await writer.write { db in try entry.insert(db) }
        return entry.id
    }

    func entry(_ id: LedgerEntry.ID) async throws -> LedgerEntry {
        try await detail(for: id).row.entry
    }
}

extension LedgerExport {
    /// The ledger's contents without the moment it was exported.
    var contents: LedgerExport {
        var copy = self
        copy.exportedAt = .distantPast
        return copy
    }
}

extension String {
    /// Whether these digits stand in the text as a number of their own. Random
    /// identifiers are left out, because any four digits turn up in one sometimes.
    func showsNumber(_ digits: String) -> Bool {
        let identifier = #/[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/#
        return replacing(identifier, with: "").split { !$0.isNumber }.contains { $0 == digits }
    }
}
