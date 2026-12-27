import Foundation
import Testing
@testable import DaijinCore

/// Made-up visits of made-up friends.
private enum Page {
    static let asha = person("asha", "Asha Raman"), kabir = person("kabir", "Kabir Menon"), meera = person("meera_eats", "Meera Iyer")

    static func person(_ handle: String, _ name: String) -> SocialProfile { SocialProfile(id: .init(handle), handle: handle, displayName: name) }

    static func item(_ id: String, by who: SocialProfile = asha, at place: Place = Spots.kiosk, on date: Date, note: String? = nil) -> FeedItem {
        let shared = SharedPlace(id: .init("\(who.handle).\(place.id.rawValue)"), reference: PlaceReference(place))
        return FeedItem(
            visit: SharedVisit(id: .init(id), userID: who.id, placeID: shared.id, visitedAt: date, visibleAt: date + 7_200, note: note, updatedAt: date),
            author: who, place: shared, isPawedByMe: false
        )
    }
}

@Suite("Search in what friends shared (made-up people only)")
struct FriendSearchTests {
    private let search = FriendSearch([
        .init(Page.item("old", on: Fixture.date(2, month: 11), note: "Filter coffee, idli"), town: "Chennai"),
        .init(Page.item("new", on: Fixture.date(12), note: "2 Idlis"), town: "Chennai"),
        .init(Page.item("k", by: Page.kabir, on: Fixture.date(10), note: "Filter coffees"), town: "Chennai"),
        .init(Page.item("goa", at: Spots.garage, on: Fixture.date(5), note: "Mutton biriyani"), place: "Low Tide", area: "Palolem", town: "Goa"),
    ], friends: [Page.asha, Page.kabir, Page.meera], calendar: Fixture.calendar)

    private func ids(_ typed: String) -> [String]? { search.find(typed)?.items.map(\.id.rawValue) }

    @Test("A dish, a place, an area, a town, a month or a person finds the visits, newest first", arguments: [
        ("idli", ["new", "old"]), ("biryani", ["goa"]), ("Goa", ["goa"]), ("palo", ["goa"]), ("low tide", ["goa"]), ("November", ["old"]),
        ("asha", ["new", "goa", "old"]), ("@kabir", ["k"]), ("raman idli", ["new", "old"]), ("dosa", []), ("kabir goa", []), ("idli in Chennai", ["new", "old"]),
    ] as [(String, [String])])
    func finds(typed: String, expected: [String]) {
        #expect(ids(typed) == expected)
    }

    @Test("Places are counted once whoever wrote them down, and friends by who they are")
    func counts() throws {
        let coffee = try #require(search.find("filter coffee"))
        #expect(coffee.items.count == 2 && coffee.placeCount == 1 && coffee.personCount == 2 && coffee.title == "Filter coffees")
        #expect(coffee.friends.isEmpty)
    }

    @Test("A friend is found by name or handle, also with nothing shared")
    func people() throws {
        #expect(search.find("mee")?.friends == [Page.meera] && search.find("mee")?.items.isEmpty == true && search.find("mee")?.isEmpty == false)
        #expect(search.find("kabir coffee")?.friends == [])
        #expect(search.find("  ") == nil && search.find("@") == nil)
        #expect(search.find("zzz")?.isEmpty == true)
    }

    @Test("Before anything is typed it offers what they had most")
    func usual() {
        #expect(search.usual(limit: 2).map(\.name) == ["Idlis", "Filter coffees"] && search.usual(limit: 2).map(\.visitCount) == [2, 2])
        #expect(FriendSearch([], friends: [], calendar: Fixture.calendar).usual().isEmpty)
    }

    @Test("Whoever shared last comes first, and those without a visit stand apart")
    func roll() {
        let roll = FriendRoll(friends: [Page.asha, Page.kabir, Page.meera], last: [Page.asha.id: Fixture.date(3), Page.kabir.id: Fixture.date(9)])
        #expect(roll.sharing.map(\.profile) == [Page.kabir, Page.asha] && roll.quiet == [Page.meera])
        let same = FriendRoll(friends: [Page.asha, Page.kabir], last: [Page.asha.id: Fixture.date(3), Page.kabir.id: Fixture.date(3)])
        #expect(same.sharing.map(\.profile) == [Page.asha, Page.kabir])
    }
}

@Suite("A friend's visits as a journal (made-up people only)")
struct FriendJournalTests {
    private let calendar = Fixture.calendar
    private let goa = Town(name: "Goa", country: "IN", centre: Coordinate(latitude: 15.4, longitude: 74), reach: 52_000)

    private func travels(_ visits: [FeedItem], away: Set<String>) -> Travels {
        Travels(stops: visits.map { item in
            TravelStop(
                id: item.id.rawValue, at: item.visit.visitedAt, town: away.contains(item.id.rawValue) ? goa : City.chennai.town, spot: nil,
                place: item.place.id.rawValue, hasPhoto: true
            )
        }, homes: [City.chennai.town], calendar: calendar)
    }

    private func outline(_ journal: FriendJournal) -> [[String]] {
        journal.months.map { month in
            month.chapters.map { chapter in
                switch chapter {
                case .days(let items): items.map(\.id.rawValue).joined(separator: " ")
                case .trip(let trip, let items): "\(trip.name): " + items.map(\.id.rawValue).joined(separator: " ")
                }
            }
        }
    }

    @Test("A trip is one chapter in the month it ended, told in the order it went, and none of its visits is told twice")
    func trip() {
        let visits = [
            Page.item("after", on: Fixture.date(6)), Page.item("g3", on: Fixture.date(2)), Page.item("g2", on: Fixture.date(1)),
            Page.item("g1", on: Fixture.date(30, month: 11)), Page.item("b2", on: Fixture.date(20, month: 11)), Page.item("b1", on: Fixture.date(19, month: 11)),
        ]
        let trips = travels(visits, away: ["g1", "g2", "g3"]).trips
        #expect(outline(FriendJournal(visits: visits.shuffled(), trips: trips, calendar: calendar)) == [["after", "Goa: g1 g2 g3"], ["b2 b1"]])
    }

    @Test("One visit is one month with one chapter, and none is nothing")
    func few() {
        #expect(outline(FriendJournal(visits: [Page.item("a", on: Fixture.now)], trips: [], calendar: calendar)) == [["a"]])
        #expect(FriendJournal(visits: [], trips: [], calendar: calendar).months.isEmpty)
    }

    @Test("Four hundred visits are all told once, and no two chapters share an identifier")
    func many() {
        let visits = (0..<400).map { Page.item("v\($0)", on: Fixture.now - Double($0) * 20 * 3600) }
        let away = Set(visits.indices.filter { $0 % 50 > 45 }.map { "v\($0)" })
        let journal = FriendJournal(visits: visits, trips: travels(visits, away: away).trips, calendar: calendar)
        let chapters = journal.months.flatMap(\.chapters)
        let told = chapters.flatMap { chapter in
            switch chapter { case .days(let items): items.map(\.id); case .trip(_, let items): items.map(\.id) }
        }
        #expect(told.count == 400 && Set(told).count == 400)
        #expect(Set(chapters.map(\.id)).count == chapters.count && Set(journal.months.map(\.id)).count == journal.months.count)
        #expect(journal.months.map(\.start) == journal.months.map(\.start).sorted(by: >))
    }

    @Test("The tables two people shared come newest first, the friend's photos before the user's own")
    func tables() {
        let me = Page.person("me", "Me")
        let theirs = [Page.item("a2", on: Fixture.date(9, 13)), Page.item("a1", on: Fixture.date(4, 13)), Page.item("alone", at: Spots.brewery, on: Fixture.date(8))]
        let mine = [Page.item("m2", by: me, on: Fixture.date(9, 14)), Page.item("m1", by: me, on: Fixture.date(4, 12)), Page.item("late", by: me, on: Fixture.date(8, 23))]
        #expect(FeedGroup.shared(theirs, with: mine, asOf: Fixture.now).map { $0.items.map(\.id.rawValue) } == [["a2", "m2"], ["a1", "m1"]])
        #expect(FeedGroup.shared(theirs, with: [], asOf: Fixture.now).isEmpty)
    }
}

@Suite("The user's own page, and what the phone holds of friends (made-up people only)")
struct OwnPageTests {
    @Test("The own page has what friends can see and nothing that waits or was taken back")
    func own() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await Handset.joined("asha", on: server)
        let shown = try await asha.visit(photo: "p1")
        try await asha.share()
        try await asha.sync.pull(now: Fixture.now)
        #expect(try await asha.store.ownPage(asOf: Fixture.now)?.visits.isEmpty == true)

        await server.passTwoHours()
        let later = Fixture.now + 7_300
        try await asha.sync.pull(now: later)
        let page = try #require(try await asha.store.ownPage(asOf: later))
        #expect(page.profile.handle == "asha_test" && page.visits.map(\.id) == [SocialPaths.remoteID(for: shown.id)] && page.places.map(\.visitCount) == [1])

        try await asha.journal.setAudience(.onlyMe, for: shown.id)
        try await asha.sync.noteAll(in: asha.journal, now: later)
        #expect(try await asha.store.ownPage(asOf: later)?.visits.isEmpty == true)
    }

    @Test("A muted friend's visits are still found, and count for when they shared last")
    func muted() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await Handset.joined("asha", on: server), vikram = try await Handset.joined("vikram", on: server)
        try await server.befriend(asha, vikram)
        try await vikram.visit(on: Fixture.date(16, 13))
        try await vikram.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: Fixture.now + 7_300)
        try await asha.store.setMuted(true, vikram.me)
        #expect(try await asha.store.sharedByFriends().map(\.author.id) == [vikram.me])
        #expect(try await asha.store.lastShared() == [vikram.me: Fixture.date(16, 13)])
        // Their own visits are no friend's.
        #expect(try await vikram.store.sharedByFriends().isEmpty)
    }
}

@Suite("What the lock screen says about friends")
struct FriendNewsTests {
    private let ask = FriendNews.Item(id: "ask.1", words: "Rohan wants to be friends")
    private let visit = FriendNews.Item(id: "visit.1", words: "Meera was somewhere to eat")

    private func rung(_ name: String, _ id: String = "visit.9") -> FriendNews.Item { .init(id: id, words: "\(name) was somewhere to eat", bell: name) }

    @Test("With notices off only a friend whose bell is on is heard of, and nothing is said twice")
    func bells() {
        #expect(FriendNews([ask, visit, rung("Asha")], told: [], all: false).line == "Asha was somewhere to eat")
        #expect(FriendNews([ask, visit], told: [], all: false).line == nil)
        #expect(FriendNews([ask, rung("Asha")], told: ["visit.9", "ask.1"], all: true).items.isEmpty)
    }

    @Test("Among many things a friend with a bell is named")
    func lines() {
        #expect(FriendNews([ask, visit], told: [], all: true).line == "2 new things from friends")
        #expect(FriendNews([ask, rung("Asha")], told: [], all: true).line == "Asha was somewhere to eat, and 1 more new thing")
        #expect(FriendNews([rung("Asha", "a"), rung("Asha", "b")], told: [], all: true).line == "Asha was somewhere to eat")
        #expect(FriendNews([rung("Asha", "a"), rung("Kabir", "b"), ask, visit], told: [], all: true).line == "Asha and Kabir were somewhere to eat, and 2 more new things")
        #expect(FriendNews([rung("Asha", "a"), rung("Kabir", "b"), rung("Meera", "c")], told: [], all: false).line == "Asha and 2 others were somewhere to eat")
    }
}
