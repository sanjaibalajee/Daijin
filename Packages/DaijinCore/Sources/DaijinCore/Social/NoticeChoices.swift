import Foundation

/// A kind of thing a friend does that the user can be told about.
public enum NoticeKind: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    /// Someone asks to be a friend, or says yes.
    case requests
    /// A friend's visit, once it can be seen.
    case visits
    case paws
    case wants
    case plans
    case notes
    case replies

    public var id: String { rawValue }

    /// The kind an entry of the activity list belongs to, by how its
    /// identifier starts. The server names its notices the same way.
    public init?(activityID: String) {
        let start = activityID.prefix { $0 != "." }
        switch start {
        case "ask", "friend": self = .requests
        case "visit": self = .visits
        case "paw": self = .paws
        case "want": self = .wants
        case "plan": self = .plans
        case "note": self = .notes
        case "reply": self = .replies
        default: return nil
        }
    }
}

/// What the user wants to be told about friends, and when not. The server
/// holds to it before it sends anything, and so do the notices this phone
/// makes itself.
public struct NoticeChoices: Codable, Hashable, Sendable {
    public var off: Set<NoticeKind>
    /// Minutes after midnight. The same twice is no quiet at all.
    public var quietFrom: Int
    public var quietTo: Int
    /// Where the phone is, so the server knows when it is night there.
    public var timeZone: String

    /// Everything, but not between ten at night and eight in the morning.
    public init(off: Set<NoticeKind> = [], quietFrom: Int = 22 * 60, quietTo: Int = 8 * 60, timeZone: String = "Asia/Kolkata") {
        self.off = off
        self.quietFrom = min(max(quietFrom, 0), 1439)
        self.quietTo = min(max(quietTo, 0), 1439)
        self.timeZone = timeZone
    }

    public var hasQuietHours: Bool { quietFrom != quietTo }

    public func wants(_ kind: NoticeKind) -> Bool { !off.contains(kind) }

    /// Whether `date` is inside the quiet hours, which may run past midnight.
    public func isQuiet(at date: Date) -> Bool {
        guard hasQuietHours else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return quietFrom < quietTo ? (quietFrom..<quietTo).contains(minute) : minute >= quietFrom || minute < quietTo
    }
}
