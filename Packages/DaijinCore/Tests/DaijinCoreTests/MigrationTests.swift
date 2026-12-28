import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Opening an older ledger")
struct MigrationTests {
    /// A ledger written before Apple Pay existed, opened by this version.
    @Test("A Gmail ledger keeps its purchases, evidence and connection")
    func upgradesAGmailLedger() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")

        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v2.sources")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                try db.execute(sql: """
                    INSERT INTO ledgerEntry VALUES ('e1', 'card', 'purchase', 'confirmed', -42500, 'INR', NULL, NULL,
                        'Cafe', 'cafe', NULL, NULL, 'card', '', '2026-12-15 12:00:00.000', NULL,
                        '2026-12-15 12:00:00.000', '2026-12-15 12:00:00.000', 0);
                    INSERT INTO observation VALUES ('o1', 'e1', 'email', 'gmail', 'mailbox', 'm1', NULL, NULL, -42500, 'INR',
                        'CAFE', 'confirmed', '2026-12-15 12:00:00.000', '2026-12-15 12:01:00.000', 'axis-1', NULL, 0);
                    INSERT INTO sourceConnection VALUES ('email', 'mailbox', 'Gmail', 's1', 1, NULL, NULL, NULL, NULL,
                        '2026-12-14 12:00:00.000');
                    """)
            }
            try old.close()
        }

        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        #expect(try await store.entry(.init("e1")).amount == .inr(paise: -42500))
        #expect(try await store.detail(for: .init("e1")).observations.count == 1)
        let gmail = try #require(try await store.sourceConnection(.email))
        #expect(gmail.accountID == nil)
        // And the new tables work on the old file.
        try await store.connectWallet(to: Fixture.card.id, now: Fixture.now)
        #expect(try await store.sourceConnection(.wallet)?.accountID == Fixture.card.id)
    }

    /// A ledger from the Apple Pay version, before statements.
    @Test("An Apple Pay ledger keeps its taps and can take a statement")
    func upgradesAWalletLedger() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v3.wallet")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                let tap = WalletLedgerTests.tap("t1")
                let candidate = ObservationCandidate(
                    source: .wallet, transport: .shortcut, sourceScope: "wallet", sourceItemID: "t1", accountID: Fixture.card.id,
                    paymentMethod: .applePay, amount: .inr(paise: -425_00), merchantText: tap.merchantText, status: .provisional,
                    eventAt: tap.eventAt, receivedAt: tap.eventAt, parserVersion: WalletTap.version
                )
                _ = try LedgerStore.insertEntry(for: candidate, accountID: Fixture.card.id, now: Fixture.now, db)
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        try await store.importStatement(try StatementImportTests.read(SyntheticStatement.axisCard()), into: Fixture.card.id, now: Fixture.now)
        let entries = try await store.export().entries
        #expect(entries.count == 3)
        #expect(entries.count { $0.kind == .purchase && $0.paymentMethod == .applePay && $0.lifecycle == .posted } == 1)
    }

    /// A ledger from the statements version, before SMS and Mail.
    @Test("Gmail and Apple Pay stay connected where they were, and Mail can join them")
    func upgradesConnections() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v4.statements")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                try db.execute(sql: """
                    INSERT INTO sourceConnection VALUES
                        ('email', 'mailbox', 'Gmail', 's1', 1, 'page-2', '2026-12-13 12:00:00.000', '2026-12-13 12:00:00.000',
                            'offline', '2026-12-14 12:00:00.000', NULL),
                        ('wallet', 'this-iphone', 'Apple Pay', 's2', 1, NULL, NULL, NULL, NULL, '2026-12-14 12:00:00.000', 'card');
                    """)
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        let gmail = try #require(try await store.sourceConnection(.email))
        #expect(gmail.sourceScope == "mailbox" && gmail.checkpoint == "page-2" && gmail.problem == .offline && gmail.lastSuccessAt != nil)
        #expect(try await store.sourceConnection(.wallet)?.accountID == Fixture.card.id)
        try await store.connectMessages(.mail, now: Fixture.now)
        #expect(try await store.sourceConnection(.email)?.sourceScope == "mailbox")
        // The card Apple Pay uses is still protected.
        await #expect(throws: LedgerError.accountHasSource) { try await store.deleteAccount(Fixture.card.id) }
    }

    /// A ledger from before Daijin knew most shops.
    @Test("Stored payments gain the shops Daijin knows now, and what the user chose stays")
    func upgradesShops() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        @Sendable func entry(_ id: String, _ name: String, key: String, _ category: SpendingCategory.ID? = nil, _ source: LedgerEntry.CategorySource? = nil,
                   kind: LedgerEntry.Kind = .purchase) -> LedgerEntry {
            LedgerEntry(
                id: .init(id), accountID: Fixture.card.id, kind: kind, lifecycle: .confirmed, amount: .inr(paise: -100_00),
                merchantName: name, merchantKey: key, categoryID: category, categorySource: source, paymentMethod: .card,
                occurredAt: Fixture.now, createdAt: Fixture.now
            )
        }
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v6.guidance")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                for entry in [
                    entry("new", "DISTRICT DI", key: "district di"),
                    entry("chosen", "DISTRICT DI", key: "district di", SpendingCategory.other, .explicit),
                    entry("taught", "Blink Comme", key: "blink comme", SpendingCategory.home, .rule),
                    entry("same-shop", "Blinkit", key: "blinkit", SpendingCategory.groceries, .alias),
                    entry("person", "Ananya Rao", key: "ananya rao"),
                    entry("undecided", "ETERNAL LIM", key: "eternal lim", kind: .unresolved),
                    entry("unnamed", "Cash purchase", key: ""),
                ] { try entry.insert(db) }
                for (key, category, day) in [("blink comme", SpendingCategory.home, 9), ("blinkit", SpendingCategory.shopping, 2)] {
                    try MerchantRule(merchantKey: key, merchantName: key, categoryID: category, createdAt: Fixture.date(day)).insert(db)
                }
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        func check(_ id: String, _ key: String, _ category: SpendingCategory.ID?, _ source: LedgerEntry.CategorySource?) async throws {
            let entry = try await store.entry(.init(id))
            #expect(entry.merchantKey == key && entry.categoryID == category && entry.categorySource == source, "\(id)")
        }
        try await check("new", "district dining", SpendingCategory.cafes, .alias)
        try await check("chosen", "district dining", SpendingCategory.other, .explicit)
        try await check("taught", "blinkit", SpendingCategory.home, .rule)
        // Two rules became one shop's. The newer one counts.
        try await check("same-shop", "blinkit", SpendingCategory.home, .rule)
        try await check("person", "ananya rao", nil, nil)
        try await check("undecided", "eternal", nil, nil)
        try await check("unnamed", "", nil, nil)
        #expect(try await store.merchantRules().map(\.merchantKey) == ["blinkit"])
    }

    /// A ledger from the SMS and Mail version, before targets.
    @Test("The weekly limit stays, no target appears by itself, and one can be set")
    func upgradesToTargets() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v5.messages")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try db.execute(sql: "UPDATE ledgerInfo SET weeklyLimitMinor = 500000")
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        #expect(try await store.weeklyLimit() == .inr(paise: 5_000_00))
        #expect(try await store.categoryTargets().isEmpty)
        try await store.setCategoryTarget(.inr(paise: 900_00), for: SpendingCategory.cafes)
        #expect(try await store.categoryTargets().map(\.weekly) == [.inr(paise: 900_00)])
    }

    /// A ledger from before limits and bills.
    @Test("Budget and payments stay, nothing about a card appears by itself, and a limit and a bill can be saved")
    func upgradesToCards() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        let month = SpendingPeriod(.month, containing: Fixture.now, calendar: Fixture.calendar)
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v8.budget")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                try LedgerEntry(
                    id: .make(), accountID: Fixture.card.id, kind: .purchase, lifecycle: .confirmed, amount: .inr(paise: -425_00),
                    merchantName: "Cafe", merchantKey: "cafe", paymentMethod: .card, occurredAt: Fixture.date(12), createdAt: Fixture.now
                ).insert(db)
                // Connected before Daijin kept how far back it read. A check since
                // then only knows about itself.
                try SourceConnection(
                    channel: .email, sourceScope: "google-1", label: "me@example.com", sessionID: "s", hasImported: true,
                    connectedAt: Fixture.date(5), coveredFrom: Fixture.date(14)
                ).insert(db)
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        #expect(try await store.sourceConnection(.email)?.coveredFrom == Fixture.date(5) - 30 * 86_400)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await store.monthlyBudget(for: month, calendar: Fixture.calendar) == nil)
        let before = try #require(try await store.cardStandings().first)
        #expect(before.limit == nil && before.used == nil && before.bill == nil)
        _ = try await store.setCreditLimit(.inr(paise: 1_00_000_00), for: [Fixture.card.id], now: Fixture.now)
        _ = try await store.saveBill(BillDraft(
            accountID: Fixture.card.id, total: .inr(paise: 425_00), minimum: nil, due: Fixture.date(25), issued: nil, calendar: Fixture.calendar
        ), now: Fixture.now)
        let after = try #require(try await store.cardStandings().first)
        #expect(after.limit?.amount == .inr(paise: 1_00_000_00) && after.bill?.isPaid == false)
    }

    /// A ledger from before the map journal.
    @Test("Payments stay as they were, none belongs to a visit, and one can be tied to a visit")
    func upgradesToVisits() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        let coffee = LedgerEntry(
            id: .init("coffee"), accountID: Fixture.card.id, kind: .purchase, lifecycle: .confirmed, amount: .inr(paise: -180_00),
            merchantName: "Kaapi Kiosk", merchantKey: "kaapi kiosk", categoryID: SpendingCategory.cafes, categorySource: .explicit,
            paymentMethod: .card, occurredAt: Fixture.date(12), createdAt: Fixture.now
        )
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v9.cards")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                try coffee.insert(db)
                #expect(try !db.tableExists("visitLink"))
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        #expect(try await store.entry(coffee.id).amount == .inr(paise: -180_00))
        #expect(try await store.spending().confirmed == .inr(paise: 180_00))
        #expect(try await store.visitLinks().isEmpty)
        #expect(try await store.unlinkedEatingOutPayments().map(\.entryID) == [coffee.id])

        let visit = Visit.ID("v1")
        try await store.linkVisit(visit, to: coffee.id, now: Fixture.now)
        #expect(try await store.visitSpending(for: [visit]).confirmed == .inr(paise: 180_00))
        #expect(try await store.unlinkedEatingOutPayments().isEmpty)
        // The link goes with its entry.
        _ = try await store.delete(coffee.id)
        #expect(try await store.visitLinks().isEmpty)
    }

    /// A ledger from before an account Daijin made could be taken back, and an
    /// overdue bill put away.
    @Test("Bills stay as they were and on Money, and an overdue one can be put away")
    func upgradesToTakenBack() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v11.answers")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                // As that version wrote it: without the new column.
                try db.execute(
                    sql: "INSERT INTO cardBill (id, accountID, totalMinor, dueAt, state, updatedAt) VALUES ('b1', ?, 90000, ?, 'confirmed', ?)",
                    arguments: [Fixture.card.id.rawValue, Fixture.date(22, month: 11), Fixture.date(4, month: 11)]
                )
                #expect(try !db.tableExists("refusedAccount"))
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        let bill = try #require(try await store.cardStandings().first?.bill)
        #expect(bill.remaining == .inr(paise: 900_00) && bill.isOnMoney(now: Fixture.now))
        _ = try await store.putAwayBill(bill.id, now: Fixture.now)
        #expect(try await store.cardStandings().first?.bill?.isOnMoney(now: Fixture.now) == false)
    }

    /// A ledger from before Daijin remembered what was deleted or answered.
    @Test("Payments stay as they were, and what is deleted or answered from now on is remembered")
    func upgradesToAnswers() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "old.sqlite")
        let coffee = MatchingTests.candidate("m1"), later = MatchingTests.candidate("s1", source: .sms, at: Fixture.date(15, 13, 1))
        do {
            let old = try DatabaseQueue(path: url.path(percentEncoded: false))
            try LedgerSchema.migrator.migrate(old, upTo: "v10.visits")
            try await old.write { db in
                try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
                try LedgerSchema.insertEssentials(db, now: Fixture.now)
                try Fixture.card.insert(db)
                try LedgerEntry(
                    id: .init("e1"), accountID: Fixture.card.id, kind: .purchase, lifecycle: .confirmed, amount: coffee.amount,
                    merchantName: "Cafe Mocha", merchantKey: "cafe mocha", categoryID: SpendingCategory.cafes, categorySource: .explicit,
                    paymentMethod: .card, occurredAt: coffee.eventAt, createdAt: Fixture.now
                ).insert(db)
                try coffee.observation(for: .init("e1"), reason: "").insert(db)
                #expect(try !db.tableExists("deletedPayment"))
            }
            try old.close()
        }
        let store = try LedgerStore(url: url, kind: .personal, now: Fixture.now)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await store.payeeRules().isEmpty)
        #expect(try await store.shopsWithoutVisits().isEmpty)

        _ = try await store.neverVisit(shopOf: .init("e1"), now: Fixture.now)
        #expect(try await store.unlinkedEatingOutPayments().isEmpty)
        _ = try await store.delete(.init("e1"), now: Fixture.now)
        #expect(try await store.ingest(later) == .replay)
        #expect(try await store.entryCount() == 0)
    }
}
