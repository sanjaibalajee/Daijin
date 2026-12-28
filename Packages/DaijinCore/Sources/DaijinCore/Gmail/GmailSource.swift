import Foundation

/// The stretch of mail one import covers. The upper bound is fixed before
/// paging starts, so mail arriving meanwhile can't shift the pages.
struct GmailWindow: Codable, Hashable {
    /// Seconds since 1970, which Gmail reads the same in every time zone.
    var after: Int
    var before: Int
    var pageToken: String?

    init(from start: Date, to end: Date) {
        after = Int(start.timeIntervalSince1970)
        before = Int(end.timeIntervalSince1970.rounded(.up))
    }

    init?(checkpoint: String) {
        guard let window = try? JSONDecoder().decode(Self.self, from: Data(checkpoint.utf8)) else { return nil }
        self = window
    }

    var checkpoint: String {
        // Three plain fields always encode.
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Bank senders, and mail someone forwarded that names one. Everything else
    /// in the mailbox stays unopened.
    var query: String {
        let domains = BankSender.domains.map(\.domain)
        let direct = "from:(\(domains.joined(separator: " OR ")))"
        let forwarded = "(\"forwarded message\" (\(domains.map { "\"\($0)\"" }.joined(separator: " OR "))))"
        return "after:\(after) before:\(before) (\(direct) OR \(forwarded))"
    }
}

/// Pages through bank alerts in one connected mailbox.
struct GmailSource: PullingObservationSource {
    let source = PaymentObservation.Source.email
    var store: LedgerStore
    var client: any GmailFetching
    var session: SourceSession
    var reader = BankEmailReader()
    var now: Date
    var pause: @Sendable (TimeInterval) async throws -> Void
    /// Small pages lose little when an import is interrupted.
    var pageSize = 25
    var simultaneousFetches = 4

    func status() async -> SourceStatus {
        guard let summary = try? await store.sourceSummary(.email) else { return .notConnected }
        return summary.status
    }

    func disconnect() async throws {
        try await store.disconnectSource(.email, removingEvidence: false)
    }

    /// This month and the last when there is no checkpoint.
    func page(after checkpoint: String?) async throws -> ObservationPage {
        let window = checkpoint.flatMap(GmailWindow.init) ?? Self.window(days: Self.firstDays(until: now), until: now)
        let listed = try await patiently {
            try await client.messageIDs(matching: window.query, pageToken: window.pageToken, limit: pageSize)
        }
        // Known messages are skipped before anything in them is requested.
        let known = try await store.knownItems(among: listed.ids, session: session, parserVersion: BankEmailReader.version)
        var page = try await read(listed.ids.filter { !known.contains($0) })

        if let token = listed.nextPageToken {
            guard token != window.pageToken else { throw GmailError.unexpected }
            var next = window
            next.pageToken = token
            page.nextCheckpoint = next.checkpoint
        } else {
            page.completedThrough = Date(timeIntervalSince1970: Double(window.before))
            page.coveredFrom = Date(timeIntervalSince1970: Double(window.after))
        }
        return page
    }

    /// Fetches and parses messages a few at a time. Each body is gone as soon as
    /// it has been read.
    func read(_ ids: [String]) async throws -> ObservationPage {
        var readings: [String: EmailReading] = [:]
        try await withThrowingTaskGroup(of: (String, EmailReading).self) { group in
            var waiting = ids.makeIterator()
            func startNext() {
                guard let id = waiting.next() else { return }
                group.addTask { (id, try await reading(id)) }
            }
            for _ in 0..<simultaneousFetches { startNext() }
            while let (id, reading) = try await group.next() {
                readings[id] = reading
                startNext()
            }
        }

        var page = ObservationPage(candidates: [], nextCheckpoint: nil)
        for id in ids {
            switch readings[id] {
            case .payment(let candidate): page.candidates.append(candidate)
            case .bill(let bill): page.bills.append(bill)
            case .ignored(let reason):
                page.ignored.append(IgnoredItem(sourceItemID: id, reason: reason, parserVersion: BankEmailReader.version))
            case nil: throw GmailError.unexpected
            }
        }
        // Oldest first, as if the alerts had been read when they arrived.
        page.candidates.sort { ($0.receivedAt, $0.sourceItemID) < ($1.receivedAt, $1.sourceItemID) }
        return page
    }

    private func reading(_ id: String) async throws -> EmailReading {
        do {
            let message = try await patiently { try await client.message(id) }
            guard message.id == id, let email = message.email(mailbox: session.sourceScope) else { return .ignored(.unreadable) }
            return reader.read(email)
        } catch GmailError.notFound {
            return .ignored(.gone)
        }
    }

    /// Waits out rate limits and short outages, then gives up with the reason.
    private func patiently<Value>(_ request: () async throws -> Value) async throws -> Value {
        var delay: TimeInterval = 1
        for _ in 0..<5 {
            try Task.checkCancellation()
            do {
                return try await request()
            } catch GmailError.busy(let retryAfter) {
                try await pause(min(max(retryAfter ?? delay, delay), 60))
                delay *= 2
            }
        }
        return try await request()
    }

    /// Back to the first of last month: this month is complete, and has a whole one
    /// to be compared with.
    static func firstDays(until now: Date) -> Int {
        let calendar = BankDate.calendar
        guard let month = calendar.dateInterval(of: .month, for: now),
              let before = calendar.dateInterval(of: .month, for: month.start - 1) else { return 31 }
        return BankDate.days(from: before.start, to: now)
    }

    /// Whole Indian days, up to this moment.
    static func window(days: Int, until now: Date) -> GmailWindow {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        return GmailWindow(from: start, to: now)
    }
}

extension SourceSummary {
    /// One status with one remedy. A problem outranks progress, and work the
    /// user has to do outranks "all fine".
    public var status: SourceStatus {
        let last = connection.lastSuccessAt
        switch connection.problem {
        case .offline?: return .offline(lastSuccess: last)
        case .accessExpired?: return .accessExpired(lastSuccess: last)
        case .accessMissing?: return .accessMissing
        case .apiDisabled?: return .needsAttention(reason: "Turn on the Gmail API in Google Cloud")
        case .busy?: return .needsAttention(reason: "Gmail is busy")
        case .unexpected?: return .needsAttention(reason: "Gmail didn’t answer properly")
        case nil: break
        }
        if !connection.hasImported { return .readyToPreview }
        if connection.checkpoint != nil { return .interrupted(lastSuccess: last) }
        if toReview > 0 { return .needsReview(count: toReview, lastSuccess: last) }
        if payments > 0 { return .ready(lastSuccess: last) }
        return bankItems > 0 ? .noMatches(lastSuccess: last) : .waitingForFirstAlert(lastSuccess: last)
    }
}
