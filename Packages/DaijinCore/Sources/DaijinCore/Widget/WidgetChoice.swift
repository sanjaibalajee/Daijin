import Foundation

/// What the user chose for one widget. A widget placed before there was a
/// choice shows the newest.
public enum WidgetChoice: Hashable, Sendable {
    /// Whatever there is news of: a friend, a photo from this day, the pick.
    case newest
    /// The user's own photos from this day or week in earlier months and years.
    case memories
    case friend(SocialProfile.ID)

    private static let friendPrefix = "friend."

    /// As the widget's settings keep it. `nil` for one this Daijin doesn't know.
    public init?(id: String) {
        switch id {
        case "newest": self = .newest
        case "memories": self = .memories
        default:
            guard id.hasPrefix(Self.friendPrefix), id.count > Self.friendPrefix.count else { return nil }
            self = .friend(.init(String(id.dropFirst(Self.friendPrefix.count))))
        }
    }

    public var id: String {
        switch self {
        case .newest: "newest"
        case .memories: "memories"
        case .friend(let id): Self.friendPrefix + id.rawValue
        }
    }
}
