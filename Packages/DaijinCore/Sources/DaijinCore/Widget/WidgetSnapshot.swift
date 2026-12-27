import Foundation

/// Everything the widget knows, handed to it by the app as one small file: a
/// friend's latest visit, photos from this day in earlier months, and the
/// week's picks. The widget reads nothing else, and there is no field for an
/// amount.
///
/// It covers a week, so the widget turns to the next day by itself while the
/// app stays closed.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    /// A friend's visit that friends can see by now.
    public struct FriendVisit: Codable, Hashable, Sendable {
        public var id: SharedVisit.ID
        public var firstName: String
        /// `nil` where only Apple knows the name: that is never written down.
        public var place: String?
        /// The picture's file, beside the snapshot.
        public var photo: String
        /// When friends could first see it, by the server's clock.
        public var visibleAt: Date

        public init(id: SharedVisit.ID, firstName: String, place: String?, photo: String, visibleAt: Date) {
            self.id = id
            self.firstName = firstName
            self.place = place
            self.photo = photo
            self.visibleAt = visibleAt
        }
    }

    /// The user's own photo, for the one day it is a memory of.
    public struct Memory: Codable, Hashable, Sendable {
        public var id: Visit.ID
        public var monthsAgo: Int
        public var place: String?
        public var photo: String
        /// The day it shows on, not the day it was taken.
        public var day: Date

        public init(id: Visit.ID, monthsAgo: Int, place: String?, photo: String, day: Date) {
            self.id = id
            self.monthsAgo = monthsAgo
            self.place = place
            self.photo = photo
            self.day = day
        }
    }

    /// The cat's place for one day.
    public struct Pick: Codable, Hashable, Sendable {
        public var id: Place.ID
        public var name: String
        public var area: String?
        public var day: Date

        public init(id: Place.ID, name: String, area: String?, day: Date) {
            self.id = id
            self.name = name
            self.area = area
            self.day = day
        }
    }

    /// The one thing the widget shows.
    public enum Content: Hashable, Sendable {
        case friend(FriendVisit)
        case memory(Memory)
        case pick(Pick)
        case cat

        public var photo: String? {
            switch self {
            case .friend(let visit): visit.photo
            case .memory(let memory): memory.photo
            case .pick, .cat: nil
            }
        }

        /// What a tap opens. The cat only opens the app.
        public var link: WidgetLink? {
            switch self {
            case .friend(let visit): .friendVisit(visit.id)
            case .memory(let memory): .visit(memory.id)
            case .pick(let pick): .pick(pick.id)
            case .cat: nil
            }
        }
    }

    /// What shows from a moment on.
    public struct Turn: Hashable, Sendable {
        public var date: Date
        public var content: Content
    }

    public var friend: FriendVisit?
    public var memories: [Memory]
    public var picks: [Pick]

    public init(friend: FriendVisit? = nil, memories: [Memory] = [], picks: [Pick] = []) {
        self.friend = friend
        self.memories = memories
        self.picks = picks
    }

    /// A friend's visit gives way after two days. It keeps the widget from
    /// standing still, and one taken back while the app was closed can't hang
    /// on a Home Screen for longer than that.
    public static let freshness: TimeInterval = 2 * 86_400
    /// How many days a snapshot looks ahead, as the picks do.
    public static let days = PickPlan.length

    // MARK: - Choosing

    /// The first that applies: a friend's fresh visit, a photo from this day,
    /// the day's pick, the cat.
    public func content(at moment: Date, calendar: Calendar) -> Content {
        if let friend, Self.isFresh(visibleAt: friend.visibleAt, at: moment) { return .friend(friend) }
        if let memory = memories.first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .memory(memory) }
        if let pick = picks.first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .pick(pick) }
        return .cat
    }

    /// What shows now, and each change after it until the snapshot runs out.
    public func turns(from now: Date, calendar: Calendar) -> [Turn] {
        let today = calendar.startOfDay(for: now)
        var moments = (1...Self.days).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        if let friend { moments += [friend.visibleAt, friend.visibleAt + Self.freshness] }
        return ([now] + moments.filter { $0 > now }.sorted()).reduce(into: []) { turns, moment in
            let content = content(at: moment, calendar: calendar)
            if turns.last?.content != content { turns.append(Turn(date: moment, content: content)) }
        }
    }

    private static func isFresh(visibleAt: Date, at moment: Date) -> Bool {
        visibleAt <= moment && moment < visibleAt + freshness
    }

    /// Friends' visits the widget may show, the best first: with a photo, seen
    /// by friends already, still fresh, and by someone who is a friend now and
    /// whom the user neither blocked nor muted.
    public static func candidates(
        in feed: [FeedItem], friends: Set<SocialProfile.ID>, leavingOut hidden: Set<SocialProfile.ID> = [], now: Date
    ) -> [FeedItem] {
        feed.filter { item in
            item.visit.photoPath?.isEmpty == false && !item.visit.isHidden && isFresh(visibleAt: item.visit.visibleAt, at: now)
                && friends.contains(item.author.id) && !hidden.contains(item.author.id)
        }
        .sorted { ($1.visit.visibleAt, $0.id.rawValue) < ($0.visit.visibleAt, $1.id.rawValue) }
    }

    // MARK: - Files

    /// Every picture it names. Any other in the folder is left over.
    public var photos: Set<String> { Set(memories.map(\.photo) + [friend?.photo].compactMap(\.self)) }

    /// The same with nothing of friends in it, as after signing out.
    public var withoutFriends: WidgetSnapshot { WidgetSnapshot(memories: memories, picks: picks) }
}
