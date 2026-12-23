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
}
