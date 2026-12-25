import Foundation
import os

/// Sends one request. Lets tests stand in for the network.
public typealias HTTPSend = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// The two read-only Gmail calls Daijin makes, bound to one account.
public struct GmailRESTClient: GmailFetching {
    private let accountID: String
    private let authorizer: any GmailAuthorizing
    private let send: HTTPSend

    public init(accountID: String, authorizer: any GmailAuthorizing, send: @escaping HTTPSend = Self.network) {
        self.accountID = accountID
        self.authorizer = authorizer
        self.send = send
    }

    /// Keeps no cache, cookies or credentials, so no mail is left on disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    public static let network: HTTPSend = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw GmailError.unexpected }
        return (data, response)
    }

    public func messageIDs(matching query: String, pageToken: String?, limit: Int) async throws -> GmailIDPage {
        struct Response: Decodable {
            struct Item: Decodable { var id: String }
            var messages: [Item]?
            var nextPageToken: String?
        }
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "maxResults", value: String(limit)),
            URLQueryItem(name: "fields", value: "messages/id,nextPageToken"),
        ]
        if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        let response: Response = try await get("messages", items)
        return GmailIDPage(ids: response.messages?.map(\.id) ?? [], nextPageToken: response.nextPageToken)
    }

    public func message(_ id: String) async throws -> GmailMessage {
        try await get("messages/\(id)", [
            URLQueryItem(name: "format", value: "full"),
            URLQueryItem(name: "fields", value: "id,internalDate,payload"),
        ])
    }

    private func get<Response: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> Response {
        guard var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)") else {
            throw GmailError.unexpected
        }
        components.queryItems = query
        // A literal plus would arrive as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacing("+", with: "%2B")
        guard let url = components.url else { throw GmailError.unexpected }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(try await authorizer.accessToken(for: accountID))", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch let error as URLError {
            throw Self.failure(for: error)
        }
        guard [200, 204].contains(response.statusCode) else { throw Self.failure(for: response, data) }
        do {
            // A search that finds nothing comes back as 204 without a body.
            return try JSONDecoder().decode(Response.self, from: response.statusCode == 204 ? Data("{}".utf8) : data)
        } catch {
            // The decoding error would quote the message. Say nothing more.
            throw GmailError.unexpected
        }
    }

    // MARK: - Failures

    static func failure(for error: URLError) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            GmailError.offline
        default: GmailError.unexpected
        }
    }

    private static let log = Logger(subsystem: "Daijin", category: "Gmail")

    private static func failure(for response: HTTPURLResponse, _ data: Data) -> GmailError {
        struct Body: Decodable {
            struct Problem: Decodable {
                struct Item: Decodable { var reason: String? }
                var errors: [Item]?
            }
            var error: Problem?
        }
        let reasons = (try? JSONDecoder().decode(Body.self, from: data))?.error?.errors?.compactMap(\.reason) ?? []
        // Google's fixed codes only. Never the reply, which can name the account.
        log.error("Gmail refused: \(response.statusCode, privacy: .public) \(reasons.joined(separator: ","), privacy: .public)")
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        switch response.statusCode {
        case 401: return .accessExpired
        case 403:
            // Google reports some limits as "forbidden".
            let isLimit = reasons.contains { ["rateLimitExceeded", "userRateLimitExceeded", "dailyLimitExceeded"].contains($0) }
            if isLimit { return .busy(retryAfter: retryAfter) }
            if reasons.contains("accessNotConfigured") { return .apiDisabled }
            return reasons.contains("insufficientPermissions") ? .accessMissing : .unexpected
        case 404: return .notFound
        case 408, 429, 500...599: return .busy(retryAfter: retryAfter)
        default: return .unexpected
        }
    }
}
