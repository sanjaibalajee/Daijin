import DaijinCore
import Foundation

/// Something for Friends to show, asked for from another tab or by a notice.
enum FriendsAsk: Equatable {
    case person(SocialProfile)
    /// Who waits for an answer.
    case people
    case activity
    /// A friend's visit, or the user's own as friends see it: its photo.
    case visit(SharedVisit.ID)
    /// One of the journal's visits: its page.
    case own(Visit.ID)
    /// Something of Together: a plan, a note, a conversation.
    case page(TogetherRoute)
    /// What a notice was about, by the name it was noted under. It is looked
    /// up only once Friends is open.
    case notice(String)
}

// What friends' visits already on this iPhone can do: stand together as one
// table, go on the map, and be left out.
extension SocialModel {
    func isMine(_ item: FeedItem) -> Bool { item.author.id == me?.session.userID }

    // MARK: - Mute

    func isMuted(_ id: SocialProfile.ID) -> Bool { muted.contains(id) }

    /// The friend is never told. The server is only where it sends the
    /// notices: it has to leave theirs out.
    func setMuted(_ isMuted: Bool, _ id: SocialProfile.ID) async {
        guard let line else { return }
        do {
            try await line.store.setMuted(isMuted, id, now: clock)
        } catch {
            app?.problem = isMuted ? "Daijin couldn’t mute them. Try again." : "Daijin couldn’t unmute them. Try again."
        }
        await reload()
        placesChanged()
        await inTurn { await self.sendWaiting() }
    }

    // MARK: - Hidden after a report

    func isHidden(_ id: SocialProfile.ID) -> Bool { hidden.contains { $0.id == id } }

    /// The friends to choose from: nobody the user reported.
    var shownFriends: [SocialProfile] { friends.filter { !isHidden($0.id) } }

    /// The user wants to see someone again whom they reported. Like muting, it
    /// is kept here, and the server only learns whose notices to send.
    func unhide(_ id: SocialProfile.ID) async {
        guard let line else { return }
        do {
            try await line.store.show(id)
        } catch {
            app?.problem = "Daijin couldn’t show them. Try again."
        }
        await reload()
        placesChanged()
        await inTurn { await self.sendWaiting() }
    }

    // MARK: - Tables

    /// Puts the visits of one table together, and finds the user's own photos
    /// among them: the journal has those, also where the server has none.
    func arrange(_ weeks: [FeedWeek], on line: Line) async throws -> ([FeedGroupWeek], [SharedVisit.ID: Moment]) {
        let now = clock, mine = try await line.store.ownVisibleVisits(asOf: now)
        let groups = await Task.detached(priority: .userInitiated) { FeedGroupWeek.arrange(weeks, with: mine, asOf: now) }.value
        let own = Set(mine.map(\.id)).intersection(groups.flatMap(\.groups).filter(\.isTable).flatMap(\.items).map(\.id))
        guard !own.isEmpty, let journal = journal(for: line) else { return (groups, [:]) }
        let moments = try await journal.visits().compactMap { visit -> (SharedVisit.ID, Moment)? in
            guard let moment = visit.moment else { return nil }
            let id = SocialPaths.remoteID(for: visit.id)
            return own.contains(id) ? (id, moment) : nil
        }
        return (groups, Dictionary(moments, uniquingKeysWith: { first, _ in first }))
    }

    /// The photo of a visit: the journal's own, or the friend's.
    func moment(of item: FeedItem) -> Moment? { ownMoments[item.id] ?? item.moment }

    /// What friends shared from the table one of the user's visits was at.
    func table(of visit: Visit, at place: Place) async -> [FeedItem] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.table(of: visit, at: place, asOf: clock)) ?? []
    }

    /// Who sat at the user's own tables in a stretch of time, and how often, most often first.
    /// From everything on this iPhone: the feed holds only the newest visits, and a year has more.
    func companions(during interval: DateInterval) async -> [YearRecap.Companion] {
        guard phase == .ready, let me = me?.session.userID, let line, let shared = await sharedByFriends(),
              let own = try? await line.store.ownVisibleVisits(asOf: clock)
        else { return [] }
        let theirs = shared.filter { !isMuted($0.author.id) }, now = clock
        let tables = await Task.detached(priority: .userInitiated) { FeedGroup.shared(theirs, with: own, asOf: now) }.value
        let mine = tables.filter { group in
            group.isTable && group.items.contains { $0.author.id == me && interval.contains($0.visit.visitedAt) }
        }
        // Once for each table, however many photos somebody took there.
        let company = mine.flatMap { Set($0.items.map(\.author)).filter { $0.id != me } }
        return Dictionary(grouping: company, by: \.id).values
            .map { YearRecap.Companion(name: $0[0].displayName, visitCount: $0.count) }
            .sorted { ($1.visitCount, $0.name) < ($0.visitCount, $1.name) }
    }

    // MARK: - Places

    func friendVisits(at place: Place) async -> [FeedItem] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.friendVisits(at: place)) ?? []
    }

    /// Where friends have been and the user hasn't. `mine` are the places the user's own pins stand for.
    func friendSpots(beyond mine: [Place], known: [Place]) async -> [FriendSpot] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.friendSpots(beyond: mine, known: known)) ?? []
    }

    /// One thing from what friends shared earlier, when nothing new has come for some days.
    func quietDay(on day: Date) async -> QuietDay? {
        guard phase == .ready, let line, let records = try? await journal(for: line)?.records() else { return nil }
        return try? await line.store.quietDay(
            on: day, visits: records.visits, places: records.places, calendar: app?.calendar ?? .autoupdatingCurrent
        )
    }

    // MARK: - Want to go

    /// A friend went there because they had seen it at the user's visit.
    func isBecauseOfMe(_ visit: SharedVisit.ID) -> Bool {
        activity.contains { $0.kind == .went && $0.visit?.id == visit }
    }

    /// Whether a friend still believes the user wants to go to this place.
    func isWanted(_ place: Place) async -> Bool {
        await !wantedVisits(at: place).isEmpty
    }

    /// The place left the user's list, so no friend is told otherwise.
    func withdrawWants(at place: Place) async {
        var kept = wants
        if kept.remove(place.id.rawValue) != nil { wants = kept }
        guard line != nil else { return }
        let wanted = await wantedVisits(at: place)
        guard !wanted.isEmpty else { return }
        for item in wanted {
            _ = await attempt([.notFound: "That visit is no longer there."]) { try await $0.setWant(false, on: item.id, now: self.clock) }
        }
        await reload()
        await inTurn { await self.sendWaiting() }
    }

    /// What a friend had at the visit that made the user want to go there, the newest.
    func wantedDish(at place: Place) async -> (friend: String, dish: String)? {
        for item in await wantedVisits(at: place) {
            let first = (item.visit.note ?? "").split(separator: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            // A sentence is no dish.
            if (2...28).contains(first.count) { return (item.author.firstName, first) }
        }
        return nil
    }

    private func wantedVisits(at place: Place) async -> [FeedItem] {
        guard phase == .ready, let line, let all = try? await line.store.wantedVisits() else { return [] }
        let here = PlaceIdentity(place)
        return all.filter { PlaceIdentity($0).isSame(as: here) || "friend.\($0.place.id.rawValue)" == place.id.rawValue }
    }

    // MARK: - Showing something in Friends

    /// Someone's page, from wherever their name or picture is.
    func show(_ person: SocialProfile) {
        asked = .person(person)
        app?.tab = .friends
    }

    /// A plan, a note or a conversation, over Friends.
    func show(_ page: TogetherRoute) {
        asked = .page(page)
        app?.tab = .friends
    }

    /// A notice was tapped.
    func openNotice(_ name: String?) {
        app?.tab = .friends
        if let name { asked = .notice(name) }
    }

    /// What is behind a notice's name by now. What has gone since leaves the list it was in.
    func resolve(notice name: String) async -> FriendsAsk {
        // A push may be about something this iPhone hasn't read yet.
        if await !holds(notice: name) { await refresh() }
        if name.hasPrefix("ask.") { return incoming.first { "ask.\($0.id.rawValue)" == name }.map { .person($0.profile) } ?? .people }
        if name.hasPrefix("visit.") { return .visit(.init(String(name.dropFirst("visit.".count)))) }
        // By now another line may be the newest there, and the list only has that one.
        if let page = await conversation(of: name) { return .page(page) }
        guard let one = activity.first(where: { $0.id == name }) else { return .activity }
        if let page = TogetherRoute(one) { return .page(page) }
        guard let visit = one.visit else { return .person(one.profile) }
        return await ask(for: visit.id)
    }

    /// Where a reply, or a line in a plan, was written. `nil` for any other
    /// notice, and once the words were taken back.
    private func conversation(of name: String) async -> TogetherRoute? {
        if name.hasPrefix("reply.") {
            let thread = try? await line?.store.replyThread(containing: .init(String(name.dropFirst("reply.".count))))
            return thread.map { .replies($0.visitID, with: $0.person) }
        }
        return planPage(ofNotice: name)
    }

    private func holds(notice name: String) async -> Bool {
        if name.hasPrefix("ask.") { return incoming.contains { "ask.\($0.id.rawValue)" == name } }
        if name.hasPrefix("visit.") { return await item(.init(String(name.dropFirst("visit.".count)))) != nil }
        if await conversation(of: name) != nil { return true }
        return activity.contains { $0.id == name }
    }

    /// One of the user's own visits: the journal's page of it, or what friends
    /// see when this iPhone's journal doesn't have it.
    func ask(for visit: SharedVisit.ID) async -> FriendsAsk {
        if let own = await ownVisit(visit) { return .own(own) }
        return .visit(visit)
    }

    /// One shared visit, the user's own or a friend's. `nil` once it was taken back.
    func item(_ id: SharedVisit.ID) async -> FeedItem? {
        guard phase == .ready, let line else { return nil }
        return try? await line.store.item(id)
    }

    /// A visit as the photo viewer takes it. `nil` when it is gone, or has no photo.
    func photo(of id: SharedVisit.ID) async -> ViewedPhoto? {
        guard let line, let app, let item = try? await line.store.item(id) else { return nil }
        await lookUp(item.applePlaceID)
        return app.viewed([item]).first
    }
}
