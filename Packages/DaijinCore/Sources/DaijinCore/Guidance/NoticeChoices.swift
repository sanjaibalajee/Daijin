import Foundation

/// Which notices the user wants, and when not. One small value, kept on the
/// iPhone, so that everything that notifies asks the same one, and a server
/// that sends notices one day can be told the same.
public struct NoticeChoices: Codable, Hashable, Sendable {
    /// What friends do that may be said on the lock screen.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Someone asks to be friends, or said yes.
        case requests
        /// Someone was at a new place.
        case visits
        case paws
        /// Someone wants to go where the user was.
        case wants
        case plans
        case notes
        case replies

        public var name: String {
            switch self {
            case .requests: "Friend requests"
            case .visits: "New visits"
            case .paws: "Paws"
            case .wants: "Want to go"
            case .plans: "Plans"
            case .notes: "Notes"
            case .replies: "Replies"
            }
        }
    }

    /// Two times of the day, in minutes after midnight. Over midnight where the
    /// first is the later one.
    public struct Quiet: Codable, Hashable, Sendable {
        public var start: Int
        public var end: Int

        public init(start: Int, end: Int) {
            self.start = min(max(start, 0), 1_439)
            self.end = min(max(end, 0), 1_439)
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(start: try container.decode(Int.self, forKey: .start), end: try container.decode(Int.self, forKey: .end))
        }

        /// Ten at night to eight in the morning.
        public static let suggested = Quiet(start: 22 * 60, end: 8 * 60)

        fileprivate func contains(_ minute: Int) -> Bool {
            start <= end ? (start..<end).contains(minute) : minute >= start || minute < end
        }
    }

    /// The kinds switched off, by stored name: one added later is on until the
    /// user says otherwise, and one this Daijin doesn't know is kept.
    private var off: Set<String> = []
    /// `nil` when any hour will do.
    public var quiet: Quiet?

    public init() {}

    private enum CodingKeys: String, CodingKey { case off, quiet }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        off = try container.decodeIfPresent(Set<String>.self, forKey: .off) ?? []
        quiet = try container.decodeIfPresent(Quiet.self, forKey: .quiet)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(off.sorted(), forKey: .off)
        try container.encodeIfPresent(quiet, forKey: .quiet)
    }

    public subscript(_ kind: Kind) -> Bool {
        get { !off.contains(kind.rawValue) }
        set { if newValue { off.remove(kind.rawValue) } else { off.insert(kind.rawValue) } }
    }

    public var kindsOn: [Kind] { Kind.allCases.filter { self[$0] } }

    // MARK: - Quiet hours

    public func isQuiet(at date: Date, calendar: Calendar) -> Bool {
        quiet?.contains(Self.minute(of: date, calendar)) ?? false
    }

    /// When to say something that was meant for `date`: then, or at the nearest
    /// time of the same day that isn't quiet. The day never changes, so "due
    /// today" and "today’s pick" stay true. That is when the quiet ends, or, if
    /// that is only tomorrow, the minute before it begins. `nil` for a day
    /// without such a minute.
    public func moved(_ date: Date, calendar: Calendar) -> Date? {
        guard let quiet, isQuiet(at: date, calendar: calendar) else { return date }
        let isEvening = quiet.start > quiet.end && Self.minute(of: date, calendar) >= quiet.start
        let minute = isEvening ? quiet.start - 1 : quiet.end
        guard let moved = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date),
              !isQuiet(at: moved, calendar: calendar) else { return nil }
        return moved
    }

    private static func minute(of date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: - On this iPhone

    private static let key = "noticeChoices"

    public static func load(from defaults: UserDefaults) -> NoticeChoices {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(NoticeChoices.self, from: $0) } ?? NoticeChoices()
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    public static func forget(in defaults: UserDefaults) { defaults.removeObject(forKey: key) }
}

extension SocialActivity.Kind {
    /// Which of the user's choices it falls under.
    public var notice: NoticeChoices.Kind {
        switch self {
        case .paw: .paws
        case .want, .went: .wants
        case .friend: .requests
        case .planAsked, .planSettled, .planCancelled, .planAnswered, .planLine: .plans
        case .noteLeft, .noteThanked: .notes
        case .reply: .replies
        }
    }
}
