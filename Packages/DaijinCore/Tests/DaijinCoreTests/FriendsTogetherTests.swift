import Foundation
import Testing
@testable import DaijinCore

/// Made-up friends' visits, without a server.
private enum Table {
    static let me = SocialProfile.ID("me")

    static func item(
        _ id: String, by person: String, at place: Place = Spots.kiosk, on date: Date, visibleAfter delay: TimeInterval = 7_200
    ) -> FeedItem {
        let reference = PlaceReference(place), shared = SharedPlace(id: .init("\(person).\(place.id.rawValue)"), reference: reference)
        return FeedItem(
            visit: SharedVisit(
                id: .init(id), userID: .init(person), placeID: shared.id, visitedAt: date, visibleAt: date + delay, note: nil, photoPath: nil,
                thumbPath: nil, updatedAt: date, isHidden: false
            ),
            author: SocialProfile(id: .init(person), handle: person, displayName: person.capitalized), place: shared, isPawedByMe: false
        )
    }

    static func week(_ items: [FeedItem]) -> [FeedWeek] {
        Dictionary(grouping: items) { Fixture.calendar.dateInterval(of: .weekOfYear, for: $0.visit.visitedAt)! }
            .map { FeedWeek(interval: $0.key, items: $0.value.sorted { $0.visit.visitedAt > $1.visit.visitedAt }) }
            .sorted { $0.interval.start > $1.interval.start }
    }

    static func ids(_ items: [FeedItem], asOf now: Date = Fixture.now) -> [[String]] {
        SameTable.tables(among: items.map(SameTable.Seat.init), asOf: now).map { $0.seats.map(\.id.rawValue) }
    }
}

@Suite("Same table: visits to one place within three hours (made-up people only)")
struct SameTableTests {
    private let noon = Fixture.date(15, 12)

    @Test("Two people at one place are a table up to three hours apart, and not a second more")
    func span() {
        let asha = Table.item("a", by: "asha", on: noon)
        #expect(Table.ids([asha, Table.item("v", by: "vikram", on: noon + 3 * 3600)]) == [["a", "v"]])
        #expect(Table.ids([asha, Table.item("v", by: "vikram", on: noon + 3 * 3600 + 1)]).isEmpty)
        // In whatever order they are read.
        #expect(Table.ids([Table.item("v", by: "vikram", on: noon + 60), asha]) == [["a", "v"]])
    }

    @Test("One person alone is no table, however often they were there")
    func alone() {
        #expect(Table.ids([Table.item("a", by: "asha", on: noon), Table.item("b", by: "asha", on: noon + 600)]).isEmpty)
        #expect(Table.ids([]).isEmpty)
        // Said twice, it is still one visit.
        #expect(Table.ids([Table.item("a", by: "asha", on: noon), Table.item("a", by: "asha", on: noon)]).isEmpty)
    }

    @Test("The same name a few steps away is the same place, and next door or in another city is not")
    func places() {
        var near = Spots.kiosk, far = Spots.kiosk, city = Spots.kiosk
        near.name = "KAAPI kiosk"
        near.coordinate = Spots.mylapore.moved(east: 60)
        far.coordinate = Spots.mylapore.moved(east: 90)
        city.coordinate = City.bengaluru.centre
        let asha = Table.item("a", by: "asha", on: noon)
        #expect(Table.ids([asha, Table.item("v", by: "vikram", at: near, on: noon)]) == [["a", "v"]])
        for other in [far, city, Spots.tiffin] { #expect(Table.ids([asha, Table.item("v", by: "vikram", at: other, on: noon)]).isEmpty) }
    }

    @Test("A long day is cut where the pause is longest, so breakfast takes nobody from lunch")
    func longDay() {
        let items = [
            Table.item("me", by: "me", on: noon - 7_200), Table.item("a", by: "asha", on: noon + 1_800), Table.item("v", by: "vikram", on: noon + 4_500),
        ]
        #expect(Table.ids(items) == [["a", "v"]])
        // Everyone within three hours of the next, over a whole day: no table is longer than three hours.
        let chain = (0..<6).map { Table.item("\($0)", by: "p\($0)", on: noon - 6 * 3600 + Double($0) * 6_000) }
        let tables = SameTable.tables(among: chain.map(SameTable.Seat.init), asOf: Fixture.now)
        #expect(tables.allSatisfy { $0.seats.last!.startedAt.timeIntervalSince($0.seats.first!.startedAt) <= SameTable.span })
        #expect(Set(tables.flatMap(\.seats).map(\.id)).count == tables.flatMap(\.seats).count)
    }

    @Test("Nothing is said before a visit is visible")
    func hidden() {
        let items = [Table.item("a", by: "asha", on: noon), Table.item("v", by: "vikram", on: noon + 600)]
        #expect(Table.ids(items, asOf: noon + 7_799).isEmpty)
        #expect(Table.ids(items, asOf: noon + 7_800) == [["a", "v"]])
    }

    @Test("The feed shows a table once, where its newest visit was, with the user's own photo last")
    func feed() {
        let last = Fixture.week.start
        let friends = [
            Table.item("solo", by: "asha", at: Spots.garage, on: noon + 3_600),
            Table.item("v", by: "vikram", on: noon), Table.item("a", by: "asha", on: noon - 600),
            // Over the end of a week.
            Table.item("late", by: "asha", at: Spots.brewery, on: last + 1_800), Table.item("early", by: "vikram", at: Spots.brewery, on: last - 1_800),
        ]
        let mine = [Table.item("me", by: "me", on: noon + 300), Table.item("mine", by: "me", at: Spots.tiffin, on: noon)]
        let weeks = FeedGroupWeek.arrange(Table.week(friends), with: mine, asOf: Fixture.now)
        #expect(weeks.map { $0.groups.map { $0.items.map(\.id.rawValue) } } == [[["solo"], ["v", "a", "me"], ["late", "early"]]])
        #expect(weeks[0].groups.map(\.isTable) == [false, true, true] && weeks[0].groups[1].id.rawValue == "v")
        // Looked through for somebody, a table stays whole and a week without them goes.
        #expect(weeks[0].keeping { $0.author.handle == "vikram" }?.groups.map { $0.items.count } == [3, 2])
        #expect(weeks[0].keeping { $0.author.handle == "bala" } == nil)
        // Alone, the user's own visits are not in their feed.
        #expect(FeedGroupWeek.arrange([], with: mine, asOf: Fixture.now).isEmpty)
    }
}

@Suite("What two people's places have in common (made-up people only)")
struct InCommonTests {
    private func theirs(_ place: Place, _ count: Int, on date: Date = Fixture.date(10)) -> FriendPlace {
        FriendPlace(place: SharedPlace(id: .init("s.\(place.id.rawValue)"), reference: PlaceReference(place)), visitCount: count, lastVisitAt: date)
    }

    private func mine(_ place: Place, _ count: Int, isSaved: Bool = false) -> MapPin {
        MapPin(place: place, visitCount: count, isSaved: isSaved, hasOnlyUnphotographedVisits: false)
    }

    @Test("Going back takes two visits from both, and new is where the user never was")
    func both() {
        let places = [theirs(Spots.kiosk, 2), theirs(Spots.tiffin, 1), theirs(Spots.brewery, 5), theirs(Spots.garage, 3)]
        let common = InCommon(theirs: places, mine: [mine(Spots.kiosk, 7), mine(Spots.tiffin, 4), mine(Spots.brewery, 1), mine(Spots.garage, 0, isSaved: true)])
        #expect(common.bothGoBack.map(\.name) == ["Kaapi Kiosk"])
        // Saved is not been to. Been to once is neither new nor gone back to.
        #expect(common.newToMe.map(\.name) == ["Lakeside Burger Garage"])
    }

    @Test("The most visited come first, then the latest, and with nothing to say it is empty")
    func order() {
        let new = InCommon(theirs: [theirs(Spots.kiosk, 1, on: Fixture.date(9)), theirs(Spots.tiffin, 1), theirs(Spots.garage, 3)], mine: [])
        #expect(new.newToMe.map(\.name) == ["Lakeside Burger Garage", "Mango Tree Tiffin Room", "Kaapi Kiosk"])
        let back = InCommon(theirs: [theirs(Spots.kiosk, 9), theirs(Spots.tiffin, 3)], mine: [mine(Spots.kiosk, 2), mine(Spots.tiffin, 3)])
        #expect(back.bothGoBack.map(\.name) == ["Mango Tree Tiffin Room", "Kaapi Kiosk"] && back.newToMe.isEmpty)
        #expect(InCommon(theirs: [], mine: [mine(Spots.kiosk, 3)]).isEmpty)
        #expect(InCommon(theirs: [theirs(Spots.kiosk, 1)], mine: [mine(Spots.kiosk, 1)]).isEmpty)
    }
}

@Suite("Mute, friends on the map and wants, on the phone (made-up people only)")
struct FriendsOnThePhoneTests {
    private let t = Fixture.now
    /// When the pretend server has let friends see everything of before.
    private let later = Fixture.now + 7_201

    /// Me with two friends: Asha twice at the kiosk and once at the garage, Bala once at the kiosk.
    private func world() async throws -> (server: ScriptedSocial, me: Handset, asha: Handset, bala: Handset) {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        try await server.befriend(me, bala)
        try await asha.visit(on: Fixture.date(16, 13), note: "Vada", photo: "p1")
        try await asha.visit(on: Fixture.date(14, 9), note: "Idli", photo: "p2")
        try await asha.visit(at: Spots.garage, on: Fixture.date(12, 13), note: "Burger", photo: "p3")
        try await bala.visit(on: Fixture.date(16, 12), note: "Chai", photo: "p4")
        try await asha.share()
        try await bala.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        return (server, me, asha, bala)
    }

    @Test("A muted friend leaves the feed, the count and the map, and stays a friend with a page, a request list and paws")
    func mute() async throws {
        let (server, me, asha, bala) = try await world()
        let own = try await me.visit(note: "Thali")
        try await me.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: SocialPaths.remoteID(for: own.id), now: t)
        try await asha.sync.push(now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.store.badge().newVisitCount == 4)

        try await me.store.setMuted(true, asha.me, now: t)
        #expect(try await me.store.muted() == [asha.me])
        #expect(try await me.feedNotes() == ["Chai"])
        #expect(try await me.store.badge().newVisitCount == 1)
        #expect(try await me.store.companions(at: Spots.kiosk).map(\.profile.id) == [bala.me])
        #expect(try await me.store.friendSpots(beyond: []).map(\.place.name) == ["Kaapi Kiosk"])
        #expect(try await me.store.table(of: own, at: Spots.kiosk, asOf: later).map(\.author.id) == [bala.me])
        // Theirs, and whatever is about the user, stays.
        #expect(try await me.store.friendPage(asha.me)?.visits.count == 3)
        #expect(try await me.store.friends().count == 2)
        #expect(try await me.store.activity().contains { $0.kind == .paw && $0.profile.id == asha.me && $0.visit?.id == SocialPaths.remoteID(for: own.id) })
        // In the list, and in no notice and no number.
        #expect(try await me.store.activity().filter { $0.profile.id == asha.me }.allSatisfy { $0.isMuted && !$0.isTold })
        // Nobody is told, and the next read changes nothing.
        await server.forgetCalls()
        try await me.sync.push(now: t)
        #expect(await server.calls.isEmpty)
        try await me.sync.pull(now: t)
        #expect(try await me.feedNotes() == ["Chai"])

        try await me.store.setMuted(false, asha.me, now: t)
        #expect(try await me.store.muted().isEmpty)
        #expect(try await me.feedNotes().count == 4)
    }

    @Test("A mute outlives signing out, and ends with the friendship and with erasing everything")
    func muteEnds() async throws {
        let (server, me, asha, bala) = try await world()
        try await me.store.setMuted(true, asha.me, now: t)
        try await me.store.setMuted(true, bala.me, now: t)
        await #expect(throws: SocialError.notFound) { try await me.store.setMuted(true, .init("nobody"), now: t) }

        try await me.sync.signOut(now: t)
        #expect(try await me.store.muted().isEmpty)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.store.muted() == [asha.me, bala.me])
        #expect(try await me.feedNotes().isEmpty)

        try await me.sync.removeFriend(asha.me, now: t)
        #expect(try await me.store.muted() == [bala.me])
        // Friends again, and from the start: she asks, because the user can't so soon.
        try await server.befriend(asha, me)
        try await me.sync.pull(now: t)
        #expect(try await me.store.friends().count == 2)
        #expect(try await me.store.muted() == [bala.me])

        try await me.store.eraseAllRecords(keepingOwed: true)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.store.muted().isEmpty)
    }

    @Test("Friends' places are one spot each, without the user's own, and keep the journal's identifier")
    func spots() async throws {
        let (_, me, _, _) = try await world()
        let all = try await me.store.friendSpots(beyond: [])
        #expect(all.map(\.place.name) == ["Kaapi Kiosk", "Lakeside Burger Garage"])
        #expect(all[0].place.visitCount == 3 && all[0].people.map(\.handle) == ["asha_test", "bala_test"])
        #expect(all[0].place.lastVisitAt == Fixture.date(16, 13) && all[0].place.thumbPath != nil && all[0].known == nil)

        var here = Spots.kiosk
        here.coordinate = Spots.mylapore.moved(north: 40)
        let left = try await me.store.friendSpots(beyond: [here], known: [Spots.garage])
        #expect(left.map(\.place.name) == ["Lakeside Burger Garage"] && left[0].known?.id == Spots.garage.id)
        #expect(try await me.store.friendVisits(at: here).map(\.visit.note) == ["Vada", "Chai", "Idli"])
    }

    @Test("A visit's page finds who was at the table, also for a visit only the user sees")
    func table() async throws {
        let (_, me, _, _) = try await world()
        let own = try await me.visit(on: Fixture.date(16, 13, 30), audience: .onlyMe)
        #expect(try await me.store.table(of: own, at: Spots.kiosk, asOf: later).map(\.visit.note) == ["Vada", "Chai"])
        #expect(try await me.store.table(of: own, at: Spots.garage, asOf: later).isEmpty)
        // Not with friends, so the feed's tables don't have it.
        #expect(try await me.store.ownVisibleVisits(asOf: later).isEmpty)
        // On a phone whose clock is behind, a visit still waiting says nothing.
        #expect(try await me.store.table(of: own, at: Spots.kiosk, asOf: Fixture.date(16, 14)).isEmpty)
    }

    @Test("A friend who wanted to go where the user went and then went is said once, and only for their first time there")
    func becauseOfTheUser() async throws {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let own = try await me.visit(at: Spots.garage, on: t - 3_600, note: "Burger", photo: "p1")
        try await me.visit(on: t - 3_600, note: "Vada", photo: "p2")
        try await asha.visit(on: t - 86_400, note: "Idli", photo: "p3")
        try await me.share()
        try await asha.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        // Both places, and Asha knew one of them before.
        for visit in try await asha.store.friendVisits(at: Spots.garage) + asha.store.friendVisits(at: Spots.kiosk) where visit.author.id == me.me {
            try await asha.sync.setWant(true, on: visit.id, now: t + 7_200)
        }
        #expect(try await asha.sync.push(now: t + 7_200).stoppedBy == nil)
        try await me.sync.pull(now: t + 7_200)
        #expect(try await me.store.activity().count { $0.kind == .want } == 2)
        #expect(try await me.store.activity().allSatisfy { $0.kind != .went })

        let went = try await asha.visit(at: Spots.garage, on: t + 86_400, note: "Burger too", photo: "p4")
        try await asha.visit(on: t + 90_000, note: "Idli again", photo: "p5")
        await server.setNow(t + 90_000)
        try await asha.share(now: t + 90_000)
        await server.passTwoHours()
        try await me.sync.pull(now: t + 100_000)
        let told = try await me.store.activity().filter { $0.kind == .went }
        #expect(told.map(\.visit?.id) == [SocialPaths.remoteID(for: went.id)])
        #expect(told.first?.profile.id == asha.me && told.first?.isNew == true && told.first?.kind.notice == .wants)
        #expect(own.id != went.id)
    }

    @Test("What the user wants is found by its place, also of a muted friend")
    func wants() async throws {
        let (_, me, asha, _) = try await world()
        let burger = try #require(try await me.store.friendVisits(at: Spots.garage).first)
        #expect(try await me.store.wantedVisits().isEmpty)
        try await me.sync.setWant(true, on: burger.id, now: t)
        try await me.store.setMuted(true, asha.me, now: t)
        let wanted = try await me.store.wantedVisits()
        #expect(wanted.map(\.id) == [burger.id] && wanted[0].isWantedByMe)
        #expect(PlaceIdentity(wanted[0]).isSame(as: PlaceIdentity(Spots.garage)))
        try await me.sync.setWant(false, on: burger.id, now: t)
        #expect(try await me.store.wantedVisits().isEmpty)
        #expect(try await me.store.item(burger.id)?.visit.note == "Burger")
        #expect(try await me.store.item(.init("nothing")) == nil)
    }
}
