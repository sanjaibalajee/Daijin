import Foundation
import Testing
@testable import DaijinCore

enum RedactedSamples {
    static let files: [URL] = {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "RedactedSamples", directoryHint: .isDirectory)
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (files ?? []).filter { ["csv", "pdf"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
    }()
}

/// Reads whatever redacted real statements lie in `RedactedSamples/`, a folder
/// git ignores. Without samples nothing here runs, and nothing is proven.
///
/// Failures name a sample by its number and never print what is in it.
@Suite("Redacted real statements", .enabled(if: !RedactedSamples.files.isEmpty))
struct RedactedStatementTests {
    /// Two whole card cycles, and the account that pays the card if it is there.
    @Test("Every sample is read in full, and together they reconcile to the paisa")
    func reconcile() async throws {
        let store = try LedgerStore.inMemory(kind: .personal, now: Fixture.now)
        var cycles = 0
        for (index, url) in RedactedSamples.files.enumerated() {
            let name = "Sample \(index + 1)"
            let readout: StatementReadout
            do {
                readout = try StatementFile().read(try Data(contentsOf: url), password: nil, now: .now)
            } catch {
                Issue.record("\(name): \(error.localizedDescription)")
                continue
            }
            let isWhole = readout.problems.isEmpty
            #expect(isWhole, "\(name) (\(readout.layout.title), \(readout.rows.count) rows) has \(readout.problems.count) problems, \(readout.unread.count) of them unread places")
            let account = Account(
                id: .init("\(readout.layout.rawValue)-\(readout.digits ?? "")"), name: readout.layout.title,
                kind: readout.layout.isCard ? .creditCard : .bank, issuer: readout.layout.issuer, createdAt: .distantPast
            )
            try await store.saveAccount(account)
            try await store.importStatement(readout, into: account.id)
            if readout.layout.isCard, isWhole { cycles += 1 }
        }
        for item in try await store.reviewItems() {
            if case .alertsToCheck(let group) = item { _ = try await store.acceptAlerts(group.rows.map(\.id)) }
        }
        let reports = try await store.statementReports()
        #expect(!reports.isEmpty)
        let unverified = reports.count { !$0.isVerified }
        #expect(unverified == 0, "\(unverified) of \(reports.count) samples can't be verified")
        #expect(cycles >= 2, "Two whole card cycles are needed to trust a layout")
    }
}
