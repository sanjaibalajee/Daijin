import Foundation

/// What an import would add. Nothing has been written yet.
public struct GmailPreview: Sendable {
    /// Newest first.
    public var payments: [ObservationCandidate]
    /// Card bills, newest first.
    public var bills: [BillNotice]
    /// Bank emails that aren't payments.
    public var otherAlerts: Int
    /// Looked like payments but couldn't be read.
    public var unreadable: Int
    /// Each card or account named, in the order first seen.
    public var accounts: [AccountHint]
    var pages: [ObservationPage]

    init(pages: [ObservationPage]) {
        self.pages = pages
        payments = pages.flatMap(\.candidates).sorted { ($1.eventAt, $0.sourceItemID) < ($0.eventAt, $1.sourceItemID) }
        bills = pages.flatMap(\.bills).sorted { $0.dueAt > $1.dueAt }
        let ignored = pages.flatMap(\.ignored).map(\.reason)
        unreadable = ignored.count { $0 == .unreadable }
        otherAlerts = ignored.count { ![.unreadable, .unrelated, .gone].contains($0) }
        accounts = payments.compactMap(\.accountHint).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// Runs imports from one Gmail account into the personal ledger.
public struct GmailImporter: Sendable {
    let store: LedgerStore
    let client: any GmailFetching
    let accountID: String
    let reader: BankEmailReader
    let now: @Sendable () -> Date
    let pause: @Sendable (TimeInterval) async throws -> Void

    /// Search results can lag, and a phone can be offline for a while. Looking
    /// back over two days again costs a few skipped IDs.
    static let overlap: TimeInterval = 2 * 86_400

    public init(
        store: LedgerStore,
        client: any GmailFetching,
        accountID: String,
        reader: BankEmailReader = .init(),
        now: @escaping @Sendable () -> Date = { .now },
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.store = store
        self.client = client
        self.accountID = accountID
        self.reader = reader
        self.now = now
        self.pause = pause
    }

    /// Reads recent alerts without writing any of them.
    /// - Parameter days: This month and the last when left out.
    public func preview(days: Int? = nil, progress: @Sendable (Int) async -> Void = { _ in }) async throws -> GmailPreview {
        try await attempt { source, _ in
            var pages: [ObservationPage] = []
            var checkpoint: String? = GmailSource.window(days: days ?? GmailSource.firstDays(until: source.now), until: source.now).checkpoint
            while let current = checkpoint {
                let page = try await source.page(after: current)
                pages.append(page)
                checkpoint = page.nextCheckpoint
                await progress(pages.reduce(0) { $0 + $1.itemCount })
            }
            return GmailPreview(pages: pages)
        }
    }

    /// Saves what the preview showed, page by page. If this is cut short, the
    /// next `refresh` finishes the same stretch of mail.
    @discardableResult
    public func save(_ preview: GmailPreview) async throws -> [IngestOutcome] {
        try await attempt { source, _ in
            var outcomes: [IngestOutcome] = []
            for page in preview.pages {
                try Task.checkCancellation()
                outcomes += try await store.commit(page, session: source.session, now: source.now)
            }
            return outcomes
        }
    }

    /// Finishes an interrupted import, then fetches what arrived since.
    ///
    /// - Parameter justPaid: Told of each purchase made within the last half hour,
    ///   once it is saved, so that its photo can be asked for in time. Not of one a
    ///   tap or a message told of before: that one was asked about already.
    @discardableResult
    public func refresh(
        progress: @Sendable (Int) async -> Void = { _ in }, justPaid: @Sendable (CaptureReport) async -> Void = { _ in }
    ) async throws -> [IngestOutcome] {
        try await attempt { source, connection in
            var outcomes: [IngestOutcome] = []
            let window = Self.window(for: connection, now: source.now)
            var checkpoint: String? = window.checkpoint
            var checked = 0
            var hasCaughtUp = false
            try await retryUnreadable(source, connection)

            while let current = checkpoint {
                let page = try await source.page(after: current)
                let settled = try await store.commit(page, session: source.session, now: source.now)
                outcomes += settled
                for (payment, outcome) in zip(page.candidates, settled) {
                    guard let report = payment.captureReport, report.isFresh(at: source.now),
                          try await store.isFirstWord(payment, outcome) else { continue }
                    await justPaid(report)
                }
                checkpoint = page.nextCheckpoint
                checked += page.itemCount
                await progress(checked)
                // An import left unfinished days ago is followed by the days since.
                let end = Date(timeIntervalSince1970: Double(window.before))
                if checkpoint == nil, !hasCaughtUp, end < source.now {
                    hasCaughtUp = true
                    checkpoint = GmailWindow(from: end - Self.overlap, to: source.now).checkpoint
                }
            }
            return outcomes
        }
    }

    /// An unfinished window starts again from its first page: known messages are
    /// skipped by ID, while an old page token could step over one.
    static func window(for connection: SourceConnection, now: Date) -> GmailWindow {
        if var unfinished = connection.checkpoint.flatMap(GmailWindow.init) {
            unfinished.pageToken = nil
            return unfinished
        }
        guard let done = connection.completedThrough else { return GmailSource.window(days: GmailSource.firstDays(until: now), until: now) }
        return GmailWindow(from: done - overlap, to: now)
    }

    /// Alerts an older version of Daijin couldn't read get another chance.
    private func retryUnreadable(_ source: GmailSource, _ connection: SourceConnection) async throws {
        var tried: Set<String> = []
        // A hundred at a time, each saved before the next.
        while true {
            let ids = try await store.itemsToReadAgain(session: source.session, olderThan: BankEmailReader.version).filter { !tried.contains($0) }
            guard !ids.isEmpty else { return }
            tried.formUnion(ids)
            var page = try await source.read(ids)
            page.nextCheckpoint = connection.checkpoint
            try await store.commit(page, session: source.session, now: source.now)
        }
    }

    /// Goes further back than the first import did. If this is cut short, the next
    /// `refresh` finishes it.
    @discardableResult
    public func readEarlier(days: Int = 90, progress: @Sendable (Int) async -> Void = { _ in }) async throws -> [IngestOutcome] {
        try await attempt { source, connection in
            // An unfinished stretch comes first, or it would be forgotten.
            guard connection.checkpoint == nil, let start = connection.coveredFrom else { return [] }
            var checkpoint: String? = GmailWindow(from: start - Double(days) * 86_400, to: start + Self.overlap).checkpoint
            var outcomes: [IngestOutcome] = []
            var checked = 0
            while let current = checkpoint {
                let page = try await source.page(after: current)
                outcomes += try await store.commit(page, session: source.session, now: source.now)
                checkpoint = page.nextCheckpoint
                checked += page.itemCount
                await progress(checked)
            }
            return outcomes
        }
    }

    // MARK: - Sessions

    /// Starts a session, and keeps the reason if it fails so the status can
    /// show the right remedy. Being stopped is not a failure.
    private func attempt<Value: Sendable>(
        _ work: (GmailSource, SourceConnection) async throws -> Value
    ) async throws -> Value {
        let connection = try await store.beginSourceSession(.email, scope: accountID)
        let source = GmailSource(
            store: store, client: client, session: connection.session, reader: reader, now: now(), pause: pause
        )
        do {
            let value = try await work(source, connection)
            try await store.recordProblem(nil, session: source.session)
            return value
        } catch let error as GmailError {
            try await store.recordProblem(error.problem, session: source.session)
            throw error
        }
    }
}
