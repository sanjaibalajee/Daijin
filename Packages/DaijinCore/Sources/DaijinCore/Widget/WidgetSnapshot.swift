import Foundation

/// Everything the widget knows, handed to it by the app as one small file: a
/// friend's latest visit, photos from this day in earlier months, and the
/// week's picks. For a widget that shows something else, by `WidgetChoice`: the
/// user's own newest photo, photos from this week in earlier months, and the
/// friends with a photo each. For a day with none of that, a friend's visit
/// from before. The widget reads nothing else, and there is no field for an amount.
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

    /// The user's own newest photo.
    public struct Own: Codable, Hashable, Sendable {
        public var id: Visit.ID
        public var place: String?
        public var photo: String
        public var startedAt: Date

        public init(id: Visit.ID, place: String?, photo: String, startedAt: Date) {
            self.id = id
            self.place = place
            self.photo = photo
            self.startedAt = startedAt
        }
    }

    /// Someone a widget may be about, by the name in its choices.
    public struct Friend: Codable, Hashable, Sendable {
        public var id: SocialProfile.ID
        public var firstName: String
        /// Their newest visit, where its picture is here.
        public var visit: FriendVisit?

        public init(id: SocialProfile.ID, firstName: String, visit: FriendVisit? = nil) {
            self.id = id
            self.firstName = firstName
            self.visit = visit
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

    /// A friend's visit from before, for one day that nothing new came for (`QuietDay`).
    public struct Earlier: Codable, Hashable, Sendable {
        public var id: SharedVisit.ID
        public var firstName: String
        /// `nil` where only Apple knows the name: that is never written down.
        public var place: String?
        public var photo: String
        public var visitedAt: Date
        /// The user was at the same table.
        public var isTogether: Bool
        /// The day it shows on.
        public var day: Date

        public init(id: SharedVisit.ID, firstName: String, place: String?, photo: String, visitedAt: Date, isTogether: Bool, day: Date) {
            self.id = id
            self.firstName = firstName
            self.place = place
            self.photo = photo
            self.visitedAt = visitedAt
            self.isTogether = isTogether
            self.day = day
        }
    }

    /// The one thing the widget shows.
    public enum Content: Hashable, Sendable {
        case friend(FriendVisit)
        case memory(Memory)
        case own(Own)
        case pick(Pick)
        case earlier(Earlier)
        case cat

        public var photo: String? {
            switch self {
            case .friend(let visit): visit.photo
            case .memory(let memory): memory.photo
            case .own(let own): own.photo
            case .earlier(let visit): visit.photo
            case .pick, .cat: nil
            }
        }

        /// What a tap opens. The cat only opens the app.
        public var link: WidgetLink? {
            switch self {
            case .friend(let visit): .friendVisit(visit.id)
            case .memory(let memory): .visit(memory.id)
            case .own(let own): .visit(own.id)
            case .pick(let pick): .pick(pick.id)
            case .earlier(let visit): .friendVisit(visit.id)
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
    /// For the days without one in `memories`: photos from around that day.
    public var around: [Memory]
    public var own: Own?
    public var friends: [Friend]
    /// Instead of the bare cat, on the next days that nothing new comes for.
    public var earlier: [Earlier]

    public init(
        friend: FriendVisit? = nil, memories: [Memory] = [], picks: [Pick] = [], around: [Memory] = [], own: Own? = nil, friends: [Friend] = [],
        earlier: [Earlier] = []
    ) {
        self.friend = friend
        self.memories = memories
        self.picks = picks
        self.around = around
        self.own = own
        self.friends = friends
        self.earlier = earlier
    }

    /// A file from before there were choices, or quiet days, has none of the
    /// last four. It goes on showing what it did until the app writes the next one.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        friend = try values.decodeIfPresent(FriendVisit.self, forKey: .friend)
        memories = try values.decode([Memory].self, forKey: .memories)
        picks = try values.decode([Pick].self, forKey: .picks)
        around = try values.decodeIfPresent([Memory].self, forKey: .around) ?? []
        own = try values.decodeIfPresent(Own.self, forKey: .own)
        friends = try values.decodeIfPresent([Friend].self, forKey: .friends) ?? []
        earlier = try values.decodeIfPresent([Earlier].self, forKey: .earlier) ?? []
    }

    /// A friend's visit gives way after two days. It keeps the widget from
    /// standing still, and one taken back while the app was closed can't hang
    /// on a Home Screen for longer than that.
    public static let freshness: TimeInterval = 2 * 86_400
    /// The same for a widget about one friend, who may not go out every day.
    /// Then the cat, and never someone or something else.
    public static let friendFreshness: TimeInterval = 7 * 86_400
    /// As the server holds a friend's visit back, so does the widget the user's
    /// own: nobody who sees the screen learns where they are now.
    public static let ownDelay: TimeInterval = 2 * 3600
    /// Friends whose newest picture is kept, besides those a widget is about.
    public static let friendsWithPhoto = 6
    /// How many days a snapshot looks ahead, as the picks do.
    public static let days = PickPlan.length
    /// How many days are looked back at ahead of time. Few, like `freshness`:
    /// a visit taken back while the app was closed is gone after them.
    public static let quietDays = 2

    // MARK: - Choosing

    /// What a widget shows, by what the user chose for it.
    public func content(_ choice: WidgetChoice = .newest, at moment: Date, calendar: Calendar) -> Content {
        switch choice {
        case .newest: newest(at: moment, calendar: calendar)
        case .memories: remembered(at: moment, calendar: calendar)
        case .friend(let id): latest(of: id, at: moment)
        }
    }

    /// The first that applies: a friend's fresh visit, a photo from this day,
    /// the day's pick, something from before with a friend, the cat.
    private func newest(at moment: Date, calendar: Calendar) -> Content {
        if let friend, Self.isFresh(visibleAt: friend.visibleAt, at: moment) { return .friend(friend) }
        if let memory = memories.first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .memory(memory) }
        if let pick = picks.first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .pick(pick) }
        if let visit = earlier.first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .earlier(visit) }
        return .cat
    }

    /// Only the user's own: a photo from this day, from this week, their newest.
    private func remembered(at moment: Date, calendar: Calendar) -> Content {
        if let memory = (memories + around).first(where: { calendar.isDate($0.day, inSameDayAs: moment) }) { return .memory(memory) }
        return own.map(Content.own) ?? .cat
    }

    private func latest(of id: SocialProfile.ID, at moment: Date) -> Content {
        guard let visit = friends.first(where: { $0.id == id })?.visit,
              Self.isFresh(visibleAt: visit.visibleAt, at: moment, for: Self.friendFreshness) else { return .cat }
        return .friend(visit)
    }

    /// What shows now, and each change after it until the snapshot runs out.
    public func turns(_ choice: WidgetChoice = .newest, from now: Date, calendar: Calendar) -> [Turn] {
        let today = calendar.startOfDay(for: now)
        var moments = (1...Self.days).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        switch choice {
        case .newest: if let friend { moments += [friend.visibleAt, friend.visibleAt + Self.freshness] }
        case .memories: break
        case .friend(let id):
            if let visit = friends.first(where: { $0.id == id })?.visit { moments += [visit.visibleAt, visit.visibleAt + Self.friendFreshness] }
        }
        return ([now] + moments.filter { $0 > now }.sorted()).reduce(into: []) { turns, moment in
            let content = content(choice, at: moment, calendar: calendar)
            if turns.last?.content != content { turns.append(Turn(date: moment, content: content)) }
        }
    }

    private static func isFresh(visibleAt: Date, at moment: Date, for time: TimeInterval = WidgetSnapshot.freshness) -> Bool {
        visibleAt <= moment && moment < visibleAt + time
    }

    /// Friends' visits the widget may show, the best first: with a photo, seen
    /// by friends already, still fresh, and by someone who is a friend now and
    /// whom the user neither blocked nor muted.
    ///
    /// Whether its author meant it for close friends alone can't be told here:
    /// the server says that to the author and to nobody else.
    public static func candidates(
        in feed: [FeedItem], friends: Set<SocialProfile.ID>, leavingOut hidden: Set<SocialProfile.ID> = [], now: Date,
        freshFor time: TimeInterval = WidgetSnapshot.freshness
    ) -> [FeedItem] {
        feed.filter { item in
            item.visit.photoPath?.isEmpty == false && !item.visit.isHidden && isFresh(visibleAt: item.visit.visibleAt, at: now, for: time)
                && friends.contains(item.author.id) && !hidden.contains(item.author.id)
        }
        .sorted { ($1.visit.visibleAt, $0.id.rawValue) < ($0.visit.visibleAt, $1.id.rawValue) }
    }

    /// The newest of these for each friend, for widgets about one of them. The
    /// friends a widget is about come first, then those with news, so that few
    /// pictures are kept.
    public static func newestByFriend(_ candidates: [FeedItem], asked: Set<SocialProfile.ID>) -> [FeedItem] {
        var seen: Set<SocialProfile.ID> = []
        let newest = candidates.filter { seen.insert($0.author.id).inserted }
        return newest.filter { asked.contains($0.author.id) } + newest.filter { !asked.contains($0.author.id) }.prefix(friendsWithPhoto)
    }

    /// The user's own newest photo that may be on a Home Screen: one every
    /// friend may see, and none from the last two hours, whatever time it was
    /// given since.
    public static func newestOwn(in visits: [Visit], now: Date) -> Visit? {
        visits.filter { visit in
            guard let moment = visit.moment, !visit.isDeleted, visit.audience == .friends else { return false }
            return max(visit.startedAt, moment.takenAt) + ownDelay <= now
        }
        .max { ($0.startedAt, $1.id.rawValue) < ($1.startedAt, $0.id.rawValue) }
    }

    // MARK: - Files

    /// Every picture it names. Any other in the folder is left over.
    public var photos: Set<String> { Set((memories + around).map(\.photo) + (friends.map(\.visit?.photo) + [friend?.photo, own?.photo]).compactMap(\.self) + earlier.map(\.photo)) }

    /// The same with nothing of friends in it, as after signing out.
    public var withoutFriends: WidgetSnapshot { WidgetSnapshot(memories: memories, picks: picks, around: around, own: own) }
    public var hasFriends: Bool { friend != nil || !friends.isEmpty || !earlier.isEmpty }
}
