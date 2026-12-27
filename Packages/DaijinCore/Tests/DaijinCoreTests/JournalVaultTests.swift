import Foundation
import Testing
@testable import DaijinCore

@Suite("Demo and personal journals stay apart")
struct JournalVaultTests {
    private let calendar = Fixture.calendar

    private func withVaults(_ body: (JournalVault, LedgerVault, URL) async throws -> Void) async throws {
        let directory = URL.temporaryDirectory.appending(path: "daijin-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = directory.appending(path: "Journal")
        try await body(try JournalVault(directory: journal, now: Fixture.now), try LedgerVault(directory: directory.appending(path: "Ledger"), now: Fixture.now), journal)
    }

    /// A place, a visit with a photo, a saved place, a remembered shop and a window.
    private func fill(_ store: JournalStore) async throws {
        try await store.upsertPlace(Spots.kiosk)
        try await store.upsertPlace(Spots.brewery)
        try await store.openWindow(CaptureWindow(sourceItemID: "tap-1", openedAt: Fixture.date(15, 13), coordinate: Spots.mylapore, accuracy: 20))
        try await store.addVisit(
            id: .init("mine"), at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Filter coffee", origin: .photo,
            moment: Spots.photo("mine", where: Spots.mylapore), window: "tap-1", now: Fixture.now
        )
        try await store.savePlace(Spots.brewery.id, now: Fixture.now)
        try await store.rememberShop("kaapi kiosk", at: Spots.kiosk.id, now: Fixture.now)
    }

    @Test("Clearing the demo leaves the personal journal byte-for-byte equal")
    func clearingDemo() async throws {
        try await withVaults { vault, ledgers, directory in
            try await fill(vault.personal)
            let file = directory.appending(path: JournalVault.personalFileName)
            let before = try await vault.personal.contents()
            let bytes = try Data(contentsOf: file)

            try await vault.loadDemo(alongside: ledgers.demo, now: Fixture.now, calendar: calendar)
            #expect(try await vault.demo.visits().count == 48)
            #expect(try await vault.personal.contents() == before, "Loading the demo adds nothing personal")
            #expect(try await ledgers.personal.visitLinks().isEmpty)
            #expect(try await ledgers.personal.entryCount() == 0)
            #expect(try await ledgers.demo.visitLinks().count == 26)

            try await vault.clearDemo()
            try await ledgers.clearDemo()
            #expect(try await vault.demo.contents().isEmpty)
            #expect(try await ledgers.demo.visitLinks().isEmpty)
            #expect(try await vault.personal.contents() == before)
            #expect(try Data(contentsOf: file) == bytes)

            // And it survives a relaunch.
            let reopened = try JournalVault(directory: directory)
            #expect(try await reopened.personal.contents() == before)
            #expect(try await reopened.demo.contents().isEmpty)
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    @Test("Erasing the personal journal leaves the demo alone")
    func erasingPersonal() async throws {
        try await withVaults { vault, ledgers, _ in
            try await vault.loadDemo(alongside: ledgers.demo, now: Fixture.now, calendar: calendar)
            let demo = try await vault.demo.contents()
            try await fill(vault.personal)
            try await vault.personal.eraseAllRecords()
            #expect(try await vault.personal.contents().isEmpty)
            #expect(try await vault.demo.contents() == demo)
            #expect(vault.store(for: .demo) === vault.demo && vault.store(for: .personal) === vault.personal)
        }
    }

    @Test("A demo file cannot be opened as the personal journal, seeded into it, or tied to real payments")
    func wrongKind() async throws {
        try await withVaults { vault, ledgers, directory in
            #expect(vault.demo.kind == .demo)
            #expect(throws: JournalError.wrongJournalKind) {
                try JournalStore(url: directory.appending(path: JournalVault.demoFileName), kind: .personal)
            }
            #expect(throws: JournalError.wrongJournalKind) {
                try JournalStore(url: directory.appending(path: JournalVault.personalFileName), kind: .demo)
            }
            try await ledgers.loadDemo(now: Fixture.now, calendar: calendar)
            await #expect(throws: JournalError.wrongJournalKind) {
                try await DemoJournal.seedIfEmpty(vault.personal, ledger: ledgers.demo, calendar: calendar)
            }
            await #expect(throws: JournalError.wrongJournalKind) {
                try await DemoJournal.seedIfEmpty(vault.demo, ledger: ledgers.personal, calendar: calendar)
            }
            await #expect(throws: LedgerError.wrongLedgerKind) {
                try await vault.loadDemo(alongside: ledgers.personal, now: Fixture.now, calendar: calendar)
            }
            // The keeper never works across the two either.
            await #expect(throws: JournalError.wrongJournalKind) { try await JournalKeeper.run(journal: vault.demo, ledger: ledgers.personal) }
            await #expect(throws: JournalError.wrongJournalKind) { try await JournalKeeper.run(journal: vault.personal, ledger: ledgers.demo) }
            #expect(try await vault.personal.contents().isEmpty)
            #expect(try await vault.demo.contents().isEmpty)
            #expect(try await ledgers.personal.entryCount() == 0)
        }
    }

    @Test("The journal's folder is never kept out of backups, and holds the sample's file once somebody looks at it")
    func folder() async throws {
        try await withVaults { vault, _, directory in
            try await fill(vault.personal)
            func names() throws -> Set<String> {
                Set(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)))
            }
            #expect(try names().contains("journal.sqlite") && !names().contains("journal-demo.sqlite"))
            #expect(vault.demo === vault.demo)
            #expect(try names().contains("journal-demo.sqlite"))
            #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
        }
        let memory = try JournalVault.inMemory(now: Fixture.now)
        #expect(memory.personal.kind == .personal && memory.demo.kind == .demo)
    }
}
