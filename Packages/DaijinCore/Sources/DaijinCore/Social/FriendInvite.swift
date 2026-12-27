import Foundation

/// `daijin://add/asha`: what the code on someone's Friends page says. It holds
/// a handle and nothing else, and opening it only shows that person: asking
/// them is the user's own tap.
public struct FriendInvite: Hashable, Sendable {
    public static let scheme = "daijin"
    public var handle: String

    public init?(handle: String) {
        let clean = handle.lowercased()
        guard clean.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil else { return nil }
        self.handle = clean
    }

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host()?.lowercased() == "add", url.query() == nil else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1 else { return nil }
        self.init(handle: parts[0])
    }

    public var url: URL { URL(string: "\(Self.scheme)://add/\(handle)")! }
}
