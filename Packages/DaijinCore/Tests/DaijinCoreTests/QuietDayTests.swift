import Foundation
import Testing
@testable import DaijinCore

@Suite("One thing from earlier, when friends are quiet (made-up people only)")
struct QuietDayTests {
    private let calendar = Fixture.calendar
    private let me = SocialProfile.ID("me")

    private func item(_ id: String, by person: String = "asha", at place: Place, on date: Date, hidden: Bool = false) -> FeedItem {
        let shared = SharedPlace(id: .init("\(person).\(place.id.rawValue)"), reference: PlaceReference(place))
        return FeedItem(
            visit: SharedVisit(
                id: .init(id), userID: .init(person), placeID: shared.id, visitedAt: date, visibleAt: date + 7_200, updatedAt: date, isHidden: hidden
            ),
            author: SocialProfile(id: .init(person), handle: person, displayName: person.capitalized), place: shared, isPawedByMe: false
        )
    }

    private func seat(_ id: String, at place: Place, on date: Date) -> SameTable.Seat {
        SameTable.Seat(Visit(id: .init(id), placeID: place.id, startedAt: date, origin: .photo, audience: .onlyMe, createdAt: date), at: place, by: me)
    }

    /// Two places I haven't been to, and a table I shared. The last thing came on the 10th at eleven.
    private var friends: [FeedItem] {
        [
            item("burger", at: Spots.garage, on: Fixture.date(5, 13)), item("beer", by: "kabir", at: Spots.brewery, on: Fixture.date(8, 20)),
            item("coffee", at: Spots.kiosk, on: Fixture.date(10, 9)),
        ]
    }
    private var mine: [SameTable.Seat] { [seat("mine", at: Spots.kiosk, on: Fixture.date(10, 9, 30))] }

    private func find(_ day: Date, _ friends: [FeedItem]? = nil, _ mine: [SameTable.Seat]? = nil) -> QuietDay? {
        QuietDay.find(friends: friends ?? self.friends, mine: mine ?? self.mine, on: day, calendar: calendar)
    }

    @Test("It takes three whole days without anything new, and ends as soon as something comes")
    func quiet() {
        #expect(find(Fixture.date(10, 12)) == nil && find(Fixture.date(13, 23)) == nil)
        #expect(find(Fixture.date(14, 0)) != nil)
        // On the 15th somebody shares again: that day and the next three are theirs.
        let more = friends + [item("dosa", by: "kabir", at: Spots.kiosk, on: Fixture.date(15, 10))]
        for day in 15...18 { #expect(find(Fixture.date(day, 20), more) == nil) }
        #expect(find(Fixture.date(19, 20), more) != nil)
        #expect(find(Fixture.date(14), []) == nil)
    }

    @Test("It is the same all day, and never the same two days running")
    func turns() {
        var shown: [String] = []
        for day in 14...28 {
            let morning = find(Fixture.date(day, 0)), night = find(Fixture.date(day, 23, 59))
            #expect(morning != nil && morning == night)
            // In whatever order they are read.
            #expect(find(Fixture.date(day, 12), friends.reversed()) == morning)
            if let morning { shown.append(morning.id) }
        }
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0 != $1 })
        // Each has its turn before one comes back.
        #expect(Set(shown.prefix(3)) == ["place.burger", "place.beer", "table.coffee"])
        // With one thing alone, every other day.
        let one = [friends[0]]
        #expect((9...12).map { find(Fixture.date($0, 9), one, [])?.id } == ["place.burger", nil, "place.burger", nil])
    }

    @Test("A table is one I was at, with friends' visits only; a place is one I haven't been to")
    func kinds() throws {
        let all = (14...16).compactMap { find(Fixture.date($0)) }
        let table = try #require(all.first { $0.kind == .table })
        #expect(table.items.map(\.id.rawValue) == ["coffee"] && table.item.author.handle == "asha")
        #expect(Set(all.filter { $0.kind == .place }.map(\.item.place.reference.name)) == [Spots.garage.name, Spots.brewery.name])
        #expect(all.allSatisfy { found in found.items.allSatisfy { $0.visit.userID != me } })
        // Without my own visit the kiosk is a place like the others.
        #expect((14...16).allSatisfy { find(Fixture.date($0), nil, [])?.kind == .place })
    }

    @Test("Going there leaves the day as it was, and the place isn't suggested again")
    func going() throws {
        let day = try #require((14...16).first { find(Fixture.date($0))?.id == "place.burger" })
        let been = mine + [seat("burgers", at: Spots.garage, on: Fixture.date(day, 13))]
        #expect(find(Fixture.date(day, 20), nil, been)?.id == "place.burger")
        for later in (day + 1)...(day + 10) { #expect(find(Fixture.date(later), nil, been)?.id != "place.burger") }
    }

    @Test("What was hidden after reports is no suggestion")
    func hidden() {
        #expect(find(Fixture.date(14), [item("burger", at: Spots.garage, on: Fixture.date(5, 13), hidden: true)], []) == nil)
    }

    @Test("From the phone's own files, nobody muted or reported is in it, and nothing younger than its two hours")
    func fromTheStore() async throws {
        let t = Fixture.now, server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server), bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        try await server.befriend(me, bala)
        try await asha.visit(at: Spots.garage, on: Fixture.date(10, 13), note: "Burger", photo: "p1")
        try await bala.visit(at: Spots.brewery, on: Fixture.date(11, 20), note: "Beer", photo: "p2", audience: .friends)
        try await asha.share()
        try await bala.share()
        try await me.sync.pull(now: t)
        func shown(_ day: Int, visits: [Visit] = []) async throws -> String? {
            try await me.store.quietDay(on: Fixture.date(day, 9), visits: visits, places: [Spots.garage], calendar: calendar)?.item.visit.note
        }
        // They came today, late as they are. The three days count from there.
        #expect(try await shown(19) == nil)
        #expect(try await Set([shown(20), shown(21)]) == ["Burger", "Beer"])
        try await me.store.setMuted(true, bala.me, now: t)
        #expect(try await shown(20) == "Burger")
        #expect(try await shown(21) == nil)
        let own = try await me.visit(at: Spots.garage, on: Fixture.date(15, 13), note: "Mine", audience: .onlyMe)
        #expect(try await shown(20, visits: [own]) == nil)

        try await me.store.setMuted(false, bala.me, now: t)
        try await me.sync.report(.profile(asha.me, reason: "Pretending"), now: t)
        #expect(try await shown(20) == "Beer")
        try await me.sync.signOut(now: t)
        #expect(try await shown(20) == nil)
    }

    @Test("A visit the user reported is no suggestion, and is gone from its place and the map as well")
    func reportedVisit() async throws {
        let t = Fixture.now, server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server), bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, bala)
        let beer = try await bala.visit(at: Spots.brewery, on: Fixture.date(11, 20), note: "Beer", photo: "p2", audience: .friends)
        try await bala.share()
        try await me.sync.pull(now: t)
        func shown() async throws -> String? {
            try await me.store.quietDay(on: Fixture.date(20, 9), visits: [], places: [], calendar: calendar)?.item.visit.note
        }
        #expect(try await shown() == "Beer")
        #expect(try await me.store.friendVisits(at: Spots.brewery).count == 1)
        #expect(try await me.store.friendSpots(beyond: []).count == 1)

        try await me.sync.report(.visit(SocialPaths.remoteID(for: beer.id), reason: "Not a place"), now: t)
        #expect(try await shown() == nil)
        #expect(try await me.store.friendVisits(at: Spots.brewery).isEmpty)
        #expect(try await me.store.friendSpots(beyond: []).isEmpty)
    }
}
