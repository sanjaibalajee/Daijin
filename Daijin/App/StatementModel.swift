import DaijinCore
import Foundation
import Observation

/// Statements as Settings shows them, and the way in for a file. Works on the
/// personal ledger only. The file, its password and what was read from it live
/// here until the sheet closes, and nowhere else.
@Observable
final class StatementModel {
    enum Step {
        case password(wasWrong: Bool)
        case preview(StatementReadout)
    }

    private(set) var reports: [StatementReport] = []
    private(set) var checked: [Account.ID: ClosedRange<Date>] = [:]
    /// What the import sheet shows. `nil` while it is closed.
    private(set) var step: Step?
    private(set) var accountID: Account.ID?
    /// Made when the statement is imported: it is from an account that is new here.
    private(set) var newAccount: Account?
    private(set) var plan: StatementPlan?
    private(set) var isWorking = false
    private(set) var imports = 0

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private var file: Data?

    private var store: LedgerStore? { app?.personalStore }

    func load() async {
        do {
            guard let store else { return }
            reports = try await store.statementReports()
            checked = try await store.checkedPeriods()
        } catch {
            app?.report(error)
        }
    }

    // MARK: - Reading a file

    func open(_ url: URL) async {
        await work { [self] _ in
            do {
                file = try await Self.contents(of: url)
            } catch {
                throw StatementError.damaged
            }
            try await read(password: nil)
        }
    }

    func open(_ data: Data) async {
        await work { [self] _ in
            file = data
            try await read(password: nil)
        }
    }

    /// Uses the password once. It is never stored.
    func unlock(with password: String) async {
        await work { [self] _ in try await read(password: password) }
    }

    private func read(password: String?) async throws {
        guard let file, let store else { return }
        do {
            let readout = try await Task.detached { try StatementFile().read(file, password: password) }.value
            let suggested = try await store.suggestedAccount(for: readout)
            // The sheet may have been closed meanwhile.
            guard self.file != nil else { return }
            self.file = nil
            // Another statement may have been on screen, and its account isn't this one's.
            accountID = nil
            newAccount = nil
            plan = nil
            step = .preview(readout)
            if let suggested { return try await choose(suggested, for: readout) }
            switch NewAccount(readout.namedBy, among: try await store.accounts(includingArchived: true)) {
            case .known(let id): try await choose(id, for: readout)
            case .new(let account): if step != nil { newAccount = account }
            case .unclear: break
            }
        } catch StatementError.passwordNeeded {
            step = .password(wasWrong: false)
        } catch StatementError.wrongPassword {
            step = .password(wasWrong: true)
        } catch {
            close()
            throw error
        }
    }

    /// Waits for iCloud to hand over a file that isn't on this iPhone yet.
    private static func contents(of url: URL) async throws -> Data {
        try await Task.detached {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var result: Result<Data, any Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { url in
                result = Result {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    // The reader refuses more than this without looking inside.
                    return size > 20_000_000 ? Data(count: 20_000_001) : try Data(contentsOf: url)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        }.value
    }

    // MARK: - Preview and import

    func choose(_ id: Account.ID) async {
        guard case .preview(let readout) = step else { return }
        await work { [self] _ in try await choose(id, for: readout) }
    }

    private func choose(_ id: Account.ID, for readout: StatementReadout) async throws {
        guard let store else { return }
        let plan = try await store.planStatement(readout, into: id)
        guard step != nil else { return }
        accountID = id
        newAccount = nil
        self.plan = plan
    }

    func importStatement() async {
        guard case .preview(let readout) = step, let accountID = accountID ?? newAccount?.id else { return }
        await work { [self] store in
            if let newAccount { try await store.saveAccount(newAccount) }
            try await store.importStatement(readout, into: accountID)
            imports += 1
            close()
            await app?.ledgerChangedOutside()
            await load()
        }
    }

    /// Returns whether the import is gone.
    func remove(_ id: StatementImport.ID) async -> Bool {
        var isRemoved = false
        await work { [self] store in
            try await store.removeStatement(id)
            isRemoved = true
            await app?.ledgerChangedOutside()
            await load()
        }
        return isRemoved
    }

    func close() {
        file = nil
        step = nil
        accountID = nil
        newAccount = nil
        plan = nil
    }

    func forget() {
        close()
        reports = []
        checked = [:]
    }

    private func work(_ change: (LedgerStore) async throws -> Void) async {
        guard !isWorking, let store else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await change(store)
        } catch {
            app?.report(error)
        }
    }
}

extension StatementReadout {
    /// What it says about whose it is, also when it prints no number.
    var namedBy: AccountHint { hint ?? AccountHint(issuer: layout.issuer, instrument: layout.isCard ? .card : .account, digits: "") }
}
