import Foundation

/// What a tap on the widget opens: `daijin://friend/…`, `daijin://visit/…` or
/// `daijin://pick/…`, beside the `daijin://add/…` of a `FriendInvite`.
///
/// Anything on the iPhone can open such a link, so it only ever shows
/// something. It names a record by its identifier, and one this iPhone doesn't
/// have shows nothing.
public enum WidgetLink: Hashable, Sendable {
    /// A friend's visit, in Friends.
    case friendVisit(SharedVisit.ID)
    /// One of the user's own, in the Journal.
    case visit(Visit.ID)
    /// A place on the map.
    case pick(Place.ID)

    private static let longest = 200

    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == FriendInvite.scheme, parts.query == nil, parts.fragment == nil
        else { return nil }
        // Split before decoding, so a slash inside an identifier stays in it.
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true)
        guard path.count == 1, let id = path[0].removingPercentEncoding, !id.isEmpty, id.count <= Self.longest else { return nil }
        switch parts.host?.lowercased() {
        case "friend": self = .friendVisit(.init(id))
        case "visit": self = .visit(.init(id))
        case "pick": self = .pick(.init(id))
        default: return nil
        }
    }

    public var url: URL {
        let (host, id) = switch self {
        case .friendVisit(let id): ("friend", id.rawValue)
        case .visit(let id): ("visit", id.rawValue)
        case .pick(let id): ("pick", id.rawValue)
        }
        // Everything but letters, digits and a few marks is written as %XX.
        let safe = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? ""
        return URL(string: "\(FriendInvite.scheme)://\(host)/\(safe)")!
    }
}
