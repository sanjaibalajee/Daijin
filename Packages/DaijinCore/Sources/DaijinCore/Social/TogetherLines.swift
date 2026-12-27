import Foundation

// What the screens ask of a plan, and what of all this stands above the feed.

extension PlanItem {
    /// Where it will be: the place it was settled on, or the only one there is.
    /// With one place nobody has to settle anything.
    public var place: Option? {
        guard status != .cancelled else { return nil }
        return settled ?? (options.count == 1 ? options[0] : nil)
    }

    /// It will happen, and the user is part of it: the place is known, and
    /// somebody else is in too.
    public var isOn: Bool { place != nil && myAnswer == .in && going.count + hiddenGoingCount > 1 }

    /// How long after its time a plan still stands on the map.
    public static let stands: TimeInterval = 3600

    /// The plan to show on its own day.
    public static func today(among plans: [PlanItem], now: Date, calendar: Calendar) -> PlanItem? {
        plans.filter { $0.isOn && calendar.isDate($0.startsAt, inSameDayAs: now) && now < $0.startsAt + stands }
            .min { ($0.startsAt, $0.id.rawValue) < ($1.startsAt, $1.id.rawValue) }
    }

    /// The user's own visit that came of it: at its place, and as close to its
    /// time as two people at one table are.
    public func visit(among visits: [Visit], at places: [Place]) -> Visit? {
        guard let spot = place?.spot else { return nil }
        let here = Set(places.filter { spot.isSame(as: $0) }.map(\.id))
        func distance(_ visit: Visit) -> TimeInterval { abs(visit.startedAt.timeIntervalSince(startsAt)) }
        return visits.filter { visit in !visit.isDeleted && visit.placeID.map(here.contains) == true && distance(visit) <= SameTable.span }
            .min { distance($0) < distance($1) }
    }
}

/// The reminder before a plan, worked out on the phone and heard by nobody else.
public struct PlanReminder: Identifiable, Hashable, Sendable {
    public static let lead: TimeInterval = 2 * 3600
    /// iOS keeps few notifications for each app.
    public static let most = 8

    public var id: SharedPlan.ID
    public var date: Date
    /// All it says of the plan. Never where, and never with whom.
    public var meal: Meal

    /// Those still to come, the next one first.
    public static func coming(from plans: [PlanItem], now: Date, calendar: Calendar) -> [PlanReminder] {
        plans.filter { $0.isOn && $0.startsAt - lead > now }
            .map { PlanReminder(id: $0.id, date: $0.startsAt - lead, meal: Meal(at: $0.startsAt, calendar: calendar)) }
            .sorted { ($0.date, $0.id.rawValue) < ($1.date, $1.id.rawValue) }
            .prefix(most).map(\.self)
    }
}

/// One quiet row above the feed.
public enum TogetherLine: Identifiable, Hashable, Sendable {
    /// Who wants to be friends, and how many there are.
    case request(SocialProfile, count: Int)
    case plan(PlanItem)
    case note(NoteItem)
    case want(SharedWant)

    public var id: String {
        switch self {
        case .request: "request"
        case .plan(let plan): "plan.\(plan.id.rawValue)"
        case .note(let note): "note.\(note.id.rawValue)"
        case .want(let want): "want.\(want.id.rawValue)"
        }
    }
}

/// Which rows stand above the feed, so that Friends stays a feed.
public struct TogetherLines: Hashable, Sendable {
    public static let most = 3

    public var shown: [TogetherLine]
    /// There is something the rows don't show.
    public var hasMore: Bool

    /// What waits for an answer comes first, then a note that just opened.
    /// After those one of each kind, so none keeps the others out.
    ///
    /// - Parameter read: Opened notes the user has looked at.
    public init(requests: [FriendRequest], plans: [PlanItem], notes: NoteBox, wants: [SharedWant], read: Set<LeftNote.ID>) {
        let ahead = plans.filter { !$0.isPast }
        let coming = ahead.filter { !$0.needsAnswer && $0.status != .cancelled && $0.myAnswer == .in }.map(TogetherLine.plan)
        let wishes = Self.open(wants, plans: plans).map(TogetherLine.want), sealed = notes.sealed.map(TogetherLine.note)
        var lines: [TogetherLine] = requests.first.map { [.request($0.profile, count: requests.count)] } ?? []
        lines += ahead.filter(\.needsAnswer).map(TogetherLine.plan)
        lines += Self.fresh(notes, read: read).map(TogetherLine.note)
        lines += coming.prefix(1) + sealed.prefix(1) + wishes.prefix(1)
        lines += coming.dropFirst() + sealed.dropFirst() + wishes.dropFirst()
        shown = Array(lines.prefix(Self.most))
        let here = Set(shown.map(\.id))
        let all = plans.map { "plan.\($0.id.rawValue)" } + (notes.sealed + notes.opened + notes.left).map { "note.\($0.id.rawValue)" }
        hasMore = lines.count > shown.count || all.contains { !here.contains($0) }
    }

    /// Notes whose words are here and weren't looked at yet, newest first.
    public static func fresh(_ notes: NoteBox, read: Set<LeftNote.ID>) -> [NoteItem] {
        notes.opened.filter { $0.state == .opened && $0.text != nil && !read.contains($0.id) }
    }

    /// Places nobody has made a plan for yet.
    public static func open(_ wants: [SharedWant], plans: [PlanItem]) -> [SharedWant] {
        wants.filter { want in
            !plans.contains { plan in !plan.isPast && plan.options.contains { $0.spot.isSame(as: want.place) } }
        }
    }
}

extension OwnPlace {
    /// Where the user has been, the most visited first and then the latest.
    public static func favouriteOrder(_ places: [OwnPlace]) -> [OwnPlace] {
        places.filter { $0.visitCount > 0 }.sorted { one, other in
            if one.visitCount != other.visitCount { return one.visitCount > other.visitCount }
            let dates = (one.lastVisitAt ?? .distantPast, other.lastVisitAt ?? .distantPast)
            return dates.0 != dates.1 ? dates.0 > dates.1 : one.place.name < other.place.name
        }
    }
}
