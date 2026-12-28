import Foundation

/// `daijin://add/asha`: what the code on someone's Friends page says. It holds
/// a handle and nothing else, and opening it only shows that person: asking
/// them is the user's own tap.
///
/// Where the owner has put up the web pages, the same invitation is also
/// `https://<their host>/add/asha`. It opens the app where it is installed, and
/// a page saying how to get it where it isn't.
public struct FriendInvite: Hashable, Sendable {
    public static let scheme = "daijin"
    public var handle: String

    public init?(handle: String) {
        let clean = handle.lowercased()
        guard clean.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil else { return nil }
        self.handle = clean
    }

    /// - Parameter host: Where this build's web pages are. A web address
    ///   anywhere else is not an invitation, and without a host none is.
    public init?(_ url: URL, host: String? = nil) {
        guard url.query() == nil, url.fragment() == nil, url.user() == nil, url.port == nil else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.scheme?.lowercased() {
        case Self.scheme:
            guard url.host()?.lowercased() == "add", parts.count == 1 else { return nil }
            self.init(handle: parts[0])
        case "https":
            guard let host = host.flatMap(Self.host), url.host()?.lowercased() == host, parts.count == 2, parts[0] == "add" else { return nil }
            self.init(handle: parts[1])
        default:
            return nil
        }
    }

    public var url: URL { URL(string: "\(Self.scheme)://add/\(handle)")! }

    /// The invitation as a web address, for sending to someone who may not
    /// have the app. `nil` while there is no page to send them to.
    public func webURL(host: String?) -> URL? {
        host.flatMap(Self.host).flatMap { URL(string: "https://\($0)/add/\(handle)") }
    }

    /// A plain host name as it was put into the build's settings, or nothing.
    public static func host(_ text: String) -> String? {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return host.wholeMatch(of: /([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}/) != nil ? host : nil
    }
}
