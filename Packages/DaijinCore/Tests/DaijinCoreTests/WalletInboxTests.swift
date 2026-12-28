import Foundation
import Testing
@testable import DaijinCore

@Suite("Taps saved while the ledger is locked")
struct WalletInboxTests {
    private let folder = URL.temporaryDirectory.appending(path: "inbox-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func inbox(on: Bool = true) throws -> WalletInbox {
        let inbox = WalletInbox(directory: folder)
        if on { try inbox.turnOn(for: Fixture.card.id) }
        return inbox
    }

    private func save(_ inbox: WalletInbox, _ amount: String? = "₹425.00", at date: Date = Fixture.date(15, 13)) throws {
        try inbox.save { WalletTap(amountText: amount, merchantText: "Cafe Mocha", cardLabel: nil, time: nil, receivedAt: date, accountID: $0) }
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).filter { $0.hasSuffix(".tap") }
    }

    @Test("Every tap gets its own file, is added once, and its file is then gone")
    func saveThenImport() async throws {
        let inbox = try inbox()
        try save(inbox, at: Fixture.date(15, 9))
        try save(inbox, at: Fixture.date(15, 15))
        try save(inbox, nil, at: Fixture.date(15, 18))
        #expect(files.count == 3)

        let store = try await WalletLedgerTests.store()
        #expect(try await store.importTaps(from: inbox) == 3)
        #expect(files.isEmpty)
        #expect(try await store.spending().awaiting == .inr(paise: 850_00))
        #expect(try await store.importTaps(from: inbox) == 0)
        #expect(try await store.entryCount() == 2)
    }

    @Test("A saved tap survives a relaunch before it is imported")
    func relaunch() async throws {
        try save(try inbox())
        let store = try await WalletLedgerTests.store()
        #expect(try await store.importTaps(from: WalletInbox(directory: folder)) == 1)
    }

    @Test("Stopped after the ledger was written but before the file was removed, the tap is not added twice")
    func interruptedCleanup() async throws {
        let inbox = try inbox()
        try save(inbox)
        let store = try await WalletLedgerTests.store()
        let waiting = try #require(try inbox.waiting().first)
        try await store.record(waiting.tap)
        // The process ended here, and the next launch starts over.
        #expect(files.count == 1)
        try await store.importTaps(from: WalletInbox(directory: folder))
        #expect(files.isEmpty)
        #expect(try await store.entryCount() == 1)
    }

    @Test("Importing twice at once adds each tap once")
    func simultaneousImports() async throws {
        let inbox = try inbox()
        for hour in 8..<20 { try save(inbox, at: Fixture.date(15, hour)) }
        let store = try await WalletLedgerTests.store()
        async let first = store.importTaps(from: inbox)
        async let second = store.importTaps(from: inbox)
        _ = try await (first, second)
        #expect(try await store.entryCount() == 12)
        #expect(files.isEmpty)
    }

    @Test("A ledger that refuses keeps the file for later")
    func refusedImport() async throws {
        let inbox = try inbox()
        try save(inbox)
        let off = try await LedgerStore.fixture()
        await #expect(throws: LedgerError.sourceSessionEnded) { try await off.importTaps(from: inbox) }
        #expect(files.count == 1)
    }

    @Test("A file that can't be opened yet is left alone, and the others still come in")
    func lockedFile() async throws {
        let inbox = try inbox()
        try save(inbox, at: Fixture.date(15, 9))
        let locked = folder.appending(path: files[0])
        try save(inbox, at: Fixture.date(15, 15))
        // Stands in for a file the phone keeps sealed until it is unlocked.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path(percentEncoded: false))
        let store = try await WalletLedgerTests.store()
        #expect(try await store.importTaps(from: inbox) == 1)
        #expect(files.count == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path(percentEncoded: false))
        #expect(try await store.importTaps(from: inbox) == 1)
        #expect(try await store.entryCount() == 2)
    }

    @Test("A damaged file becomes a draft instead of disappearing")
    func damagedFile() async throws {
        let inbox = try inbox()
        try Data("not a tap".utf8).write(to: folder.appending(path: "broken.tap"))
        let store = try await WalletLedgerTests.store()
        #expect(try await store.importTaps(from: inbox) == 1)
        #expect(try await store.reviewItems().contains { if case .draft = $0 { true } else { false } })
        #expect(files.isEmpty)
    }

    @Test("Turned off, a tap is refused instead of pretending to be saved")
    func turnedOff() throws {
        #expect(throws: WalletInboxError.turnedOff) { try save(try inbox(on: false)) }
        let inbox = try inbox()
        try save(inbox)
        try inbox.turnOff()
        #expect(throws: WalletInboxError.turnedOff) { try save(inbox) }
        // What came before is still there until someone decides about it.
        #expect(files.count == 1)
        try inbox.empty()
        #expect(files.isEmpty)
    }

    @Test("A tap that can't be written is reported as not saved")
    func fullDisk() throws {
        let inbox = try inbox()
        let path = folder.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }
        #expect(throws: WalletInboxError.notSaved) { try save(inbox) }
    }

    @Test("A setup that can't be read yet still keeps the tap, for the card chosen in the ledger")
    func unreadableSetup() async throws {
        let inbox = try inbox()
        let setup = folder.appending(path: "setup.json").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: setup)
        try save(inbox)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: setup)
        let store = try await WalletLedgerTests.store()
        try await store.importTaps(from: inbox)
        #expect(try await store.confirmedRows(matching: .everything).isEmpty)
        #expect(try await store.spending(matching: LedgerFilter(accountID: Fixture.card.id)).awaiting == .inr(paise: 425_00))
    }

    @Test("The sample goes through a folder and a ledger of its own")
    func sample() async throws {
        let inbox = try inbox()
        let rehearsal = folder.appending(path: "sample", directoryHint: .isDirectory)
        let row = try #require(try await WalletSample.run(in: rehearsal))
        #expect(row.entry.amount == .inr(paise: -425_00) && row.entry.lifecycle == .provisional)
        #expect(!FileManager.default.fileExists(atPath: rehearsal.path(percentEncoded: false)))
        #expect(try inbox.waiting().isEmpty)
    }
}
