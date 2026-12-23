#if DEBUG
import Foundation

/// A pretend mailbox for tests, previews and UI tests. It never opens a
/// connection, and release builds don't contain it.
public actor ScriptedGmail: GmailFetching, GmailAuthorizing {
    public enum Call: Hashable, Sendable {
        case list(pageToken: String?)
        case body(String)
    }

    public private(set) var account: GmailAccount
    public private(set) var calls: [Call] = []
    public private(set) var isRevoked = false
    private var messages: [(date: Date, message: GmailMessage)]
    private var failures: [@Sendable (Call, Int) -> (any Error)?] = []
    private var connectError: (any Error)?
    private let delay: Duration

    public init(
        account: GmailAccount = .init(id: "scripted", email: "alerts@example.com"),
        messages: [GmailMessage] = [],
        delay: Duration = .zero
    ) {
        self.account = account
        self.messages = messages.map { ($0.receivedAt ?? .distantPast, $0) }
        self.delay = delay
    }

    // MARK: - Script

    public func deliver(_ message: GmailMessage) { messages.append((message.receivedAt ?? .distantPast, message)) }
    public func remove(_ id: String) { messages.removeAll { $0.message.id == id } }
    public func use(_ account: GmailAccount) { self.account = account }
    public func failConnecting(with error: (any Error)?) { connectError = error }
    public func forgetCalls() { calls = [] }

    /// Fails a call when `rule` returns an error. It gets the call and how many
    /// calls came before it. `nil` clears every rule.
    public func fail(_ rule: (@Sendable (Call, Int) -> (any Error)?)?) {
        failures = rule.map { [$0] } ?? []
    }

    // MARK: - Gmail

    public func messageIDs(matching query: String, pageToken: String?, limit: Int) async throws -> GmailIDPage {
        try await record(.list(pageToken: pageToken))
        func bound(_ name: String) -> Double? {
            query.split(separator: " ").first { $0.hasPrefix(name) }.flatMap { Double($0.dropFirst(name.count)) }
        }
        let after = bound("after:") ?? 0, before = bound("before:") ?? .infinity
        // Newest first, like Gmail.
        let ids = messages
            .filter { $0.date.timeIntervalSince1970 >= after && $0.date.timeIntervalSince1970 < before }
            .sorted { $0.date > $1.date }
            .map(\.message.id)
        let start = pageToken.flatMap(Int.init) ?? 0
        let end = min(start + limit, ids.count)
        return GmailIDPage(ids: start < end ? Array(ids[start..<end]) : [], nextPageToken: end < ids.count ? String(end) : nil)
    }

    public func message(_ id: String) async throws -> GmailMessage {
        try await record(.body(id))
        guard let found = messages.first(where: { $0.message.id == id }) else { throw GmailError.notFound }
        return found.message
    }

    private func record(_ call: Call) async throws {
        let index = calls.count
        calls.append(call)
        if let error = failures.lazy.compactMap({ $0(call, index) }).first { throw error }
        if delay > .zero { try await Task.sleep(for: delay) }
        if isRevoked { throw GmailError.accessExpired }
    }

    // MARK: - Sign-in

    public func connect(expecting expected: GmailAccount?) async throws -> GmailAccount {
        if let connectError { throw connectError }
        if let expected, expected.id != account.id { throw GmailError.wrongAccount }
        isRevoked = false
        return account
    }

    public func accessToken(for accountID: String) async throws -> String {
        guard accountID == account.id else { throw GmailError.wrongAccount }
        if isRevoked { throw GmailError.accessExpired }
        return "scripted-token"
    }

    public func revoke() async throws { isRevoked = true }
}

extension GmailMessage {
    /// Builds a message the way Gmail would deliver it.
    public init(
        scripted id: String,
        from sender: String,
        subject: String = "Transaction alert",
        authentication: String? = nil,
        plain: String? = nil,
        html: String? = nil,
        receivedAt: Date
    ) {
        func part(_ type: String, _ text: String) -> Part {
            let data = Data(text.utf8).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
            return Part(mimeType: type, body: .init(data: data))
        }
        self.id = id
        internalDate = String(Int64(receivedAt.timeIntervalSince1970 * 1000))
        payload = Part(
            mimeType: "multipart/alternative",
            headers: [.init(name: "From", value: sender), .init(name: "Subject", value: subject)]
                + (authentication.map { [.init(name: "Authentication-Results", value: $0)] } ?? []),
            parts: [plain.map { part("text/plain", $0) }, html.map { part("text/html", $0) }].compactMap(\.self)
        )
    }
}
#endif
