import Foundation

/// The Google account a mailbox belongs to.
public struct GmailAccount: Hashable, Sendable {
    /// Google's stable identifier. An address can change, this can't.
    public var id: String
    public var email: String

    public init(id: String, email: String) {
        self.id = id
        self.email = email
    }
}

/// What can go wrong with Gmail, split by what the user can do about it.
public enum GmailError: Error, Hashable, Sendable {
    case offline
    /// Access was revoked or ran out. Signing in again fixes it.
    case accessExpired
    /// Signed in without permission to read mail.
    case accessMissing
    /// The Gmail API isn't enabled in the Google Cloud project this build uses.
    case apiDisabled
    /// Rate limited or briefly unavailable.
    case busy(retryAfter: TimeInterval?)
    /// One message no longer exists.
    case notFound
    /// A different Google account than the connected one.
    case wrongAccount
    case unexpected

    var problem: SourceProblem {
        switch self {
        case .offline: .offline
        case .accessExpired, .wrongAccount: .accessExpired
        case .accessMissing: .accessMissing
        case .apiDisabled: .apiDisabled
        case .busy: .busy
        case .notFound, .unexpected: .unexpected
        }
    }
}

/// Reads mail. There is deliberately no way to change or delete any.
public protocol GmailFetching: Sendable {
    func messageIDs(matching query: String, pageToken: String?, limit: Int) async throws -> GmailIDPage
    func message(_ id: String) async throws -> GmailMessage
}

/// Signs in to Google and hands out short-lived tokens. The SDK keeps the
/// lasting credentials in the Keychain, so Daijin never stores any.
public protocol GmailAuthorizing: Sendable {
    /// Shows Google's consent. Returns only when read access was granted.
    /// - Parameter expected: On a reconnect, the only account to accept.
    func connect(expecting expected: GmailAccount?) async throws -> GmailAccount
    /// A valid token for exactly this account, or an error.
    func accessToken(for accountID: String) async throws -> String
    /// Withdraws Daijin's access at Google and forgets the account here.
    /// The account is forgotten even when Google can't be reached.
    func revoke() async throws
}

public struct GmailIDPage: Sendable {
    public var ids: [String]
    public var nextPageToken: String?

    public init(ids: [String], nextPageToken: String?) {
        self.ids = ids
        self.nextPageToken = nextPageToken
    }
}

/// One message as Gmail returns it. Held only while it is read.
public struct GmailMessage: Decodable, Sendable, CustomStringConvertible, CustomReflectable {
    struct Part: Decodable {
        struct Header: Decodable {
            var name: String
            var value: String
        }
        struct Body: Decodable {
            var data: String?
            var attachmentId: String?
        }

        var mimeType: String?
        var filename: String?
        var headers: [Header]?
        var body: Body?
        var parts: [Part]?
    }

    public var id: String
    var internalDate: String?
    var payload: Part?

    public var description: String { "GmailMessage(private)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    /// When Gmail received it. `nil` for a malformed response.
    var receivedAt: Date? {
        internalDate.flatMap(Int64.init).map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }

    /// Decodes the text parts and drops everything else, attachments included.
    func email(mailbox: String) -> BankEmail? {
        guard let receivedAt, let payload else { return nil }
        var plain: [String] = []
        var html: [String] = []
        Self.collect(payload, depth: 0, plain: &plain, html: &html)
        func headers(_ name: String) -> [String] {
            (payload.headers ?? []).filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
        }
        return BankEmail(
            mailbox: mailbox,
            messageID: id,
            sender: headers("From").count == 1 ? headers("From")[0] : "",
            subject: headers("Subject").first ?? "",
            // Gmail adds its verdict above anything the message arrived with.
            authentication: headers("Authentication-Results").first,
            plainText: plain.isEmpty ? nil : plain.joined(separator: "\n"),
            html: html.isEmpty ? nil : html.joined(separator: "\n"),
            receivedAt: receivedAt
        )
    }

    private static func collect(_ part: Part, depth: Int, plain: inout [String], html: inout [String]) {
        guard depth < 12, (part.filename ?? "").isEmpty, part.body?.attachmentId == nil else { return }
        switch part.mimeType?.lowercased() {
        case "text/plain"?: decode(part).map { plain.append($0) }
        case "text/html"?: decode(part).map { html.append($0) }
        default: break
        }
        for child in part.parts ?? [] { collect(child, depth: depth + 1, plain: &plain, html: &html) }
    }

    private static func decode(_ part: Part) -> String? {
        guard let encoded = part.body?.data else { return nil }
        var base64 = encoded.replacing("-", with: "+").replacing("_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return nil }
        // Old bank systems still send Windows text, sometimes labelled UTF-8.
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
    }
}
