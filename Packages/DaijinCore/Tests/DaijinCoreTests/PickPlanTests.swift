import Foundation
import Testing
@testable import DaijinCore

@Suite("One new place a day (made-up places only)")
struct PickPlanTests {
    private let calendar = Fixture.calendar
    private let now = Fixture.now

    private func places(_ prefix: String, _ count: Int, _ reason: PickCandidate.Reason) -> [PickCandidate] {
        (0..<count).map { PickCandidate(Place.ID("\(prefix)\($0)"), reason) }
    }

    @Test("A week of different places, the same each time it is worked out, and a mix of reasons")
    func week() {
        let all = places("friend", 5, .friend) + places("saved", 5, .saved) + places("starter", 30, .starter)
        var one = PickPlan(), other = PickPlan()
        one.extend(from: all, now: now, calendar: calendar)
        other.extend(from: all.reversed(), now: now + 60, calendar: calendar)
        #expect(one == other)
        #expect(one.days.count == PickPlan.length && Set(one.days.map(\.place)).count == PickPlan.length)
        let reasons = Set(one.days.prefix(3).compactMap { day in all.first { $0.place == day.place }?.reason })
        #expect(reasons.count == 3)
        #expect(one.pick(on: now, calendar: calendar) == one.days.first?.place)
    }

    @Test("Today holds when its place is saved or visited, and a later day gives its place up")
    func changes() throws {
        let all = places("starter", 30, .starter)
        var plan = PickPlan()
        plan.extend(from: all, now: now, calendar: calendar)
        let today = plan.days[0].place, later = plan.days[3].place
        plan.extend(from: all.filter { $0.place != today && $0.place != later }, now: now, calendar: calendar)
        #expect(plan.days[0].place == today)
        #expect(plan.days.count == PickPlan.length && !plan.days.contains { $0.place == later })
        // Tomorrow is what was planned for it.
        let next = plan.days[1].place, tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        plan.extend(from: all, now: tomorrow, calendar: calendar)
        #expect(plan.pick(on: tomorrow, calendar: calendar) == next && plan.pick(on: now, calendar: calendar) == nil)
    }

    @Test("Nothing comes round again while there is something new, and a short list still fills what it can")
    func memory() throws {
        let all = places("starter", 25, .starter)
        var plan = PickPlan(), seen: [Place.ID] = []
        for offset in 0..<18 {
            let day = try #require(calendar.date(byAdding: .day, value: offset, to: now))
            plan.extend(from: all, now: day, calendar: calendar)
            seen.append(try #require(plan.pick(on: day, calendar: calendar)))
        }
        #expect(Set(seen).count == 18)
        var short = PickPlan()
        short.extend(from: places("saved", 2, .saved), now: now, calendar: calendar)
        #expect(short.days.count == 2)
        short.extend(from: [], now: now, calendar: calendar)
        #expect(short.days.count == 1)
        var none = PickPlan()
        none.extend(from: [], now: now, calendar: calendar)
        #expect(none.days.isEmpty && none.pick(on: now, calendar: calendar) == nil)
        #expect(try JSONDecoder().decode(PickPlan.self, from: JSONEncoder().encode(plan)) == plan)
    }

    @Test("A day knows why its place was picked, and a plan from before that is still read")
    func reasons() throws {
        let all = places("friend", 9, .friend) + places("saved", 9, .saved)
        var plan = PickPlan()
        plan.extend(from: all, now: now, calendar: calendar)
        for day in plan.days { #expect(day.reason == all.first { $0.place == day.place }?.reason) }
        #expect(plan.day(on: now, calendar: calendar) == plan.days.first)

        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any])
        let days = try #require(json["days"] as? [[String: Any]])
        json["days"] = days.map { day in day.filter { ["date", "place"].contains($0.key) } }
        var old = try JSONDecoder().decode(PickPlan.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.days.map(\.place) == plan.days.map(\.place) && old.days.allSatisfy { $0.reason == nil })
        #expect(old.pick(on: now, calendar: calendar) == plan.days.first?.place)
        old.extend(from: all, now: now, calendar: calendar)
        #expect(old.days.map(\.place) == plan.days.map(\.place))
    }

    @Test("A plan holds when the iPhone flies to another time zone")
    func flight() {
        let all = places("starter", 30, .starter)
        var plan = PickPlan(), away = calendar
        plan.extend(from: all, now: now, calendar: calendar)
        let planned = plan.days.map(\.place)
        for zone in [8 * 3_600, -5 * 3_600] {
            away.timeZone = TimeZone(secondsFromGMT: zone)!
            // The same day in every one of them.
            #expect(plan.pick(on: Fixture.date(16, 19), calendar: away) == planned[0])
            plan.extend(from: all, now: Fixture.date(16, 19), calendar: away)
            #expect(plan.days.map(\.place) == planned && plan.days[0].date == away.startOfDay(for: now))
        }
    }

    @Test("Another place for today is a new one, and with nothing new left the days change places")
    func another() throws {
        let all = places("starter", 30, .starter)
        var plan = PickPlan()
        plan.extend(from: all, now: now, calendar: calendar)
        let first = try #require(plan.pick(on: now, calendar: calendar)), rest = plan.days.dropFirst().map(\.place)
        let isOther = plan.another(from: all, now: now, calendar: calendar)
        #expect(isOther)
        let second = try #require(plan.day(on: now, calendar: calendar))
        #expect(second.place != first && second.reason == .starter && !rest.contains(second.place))
        #expect(plan.days.dropFirst().map(\.place) == rest && !plan.days.contains { $0.place == first })

        let few = places("saved", 3, .saved)
        var short = PickPlan()
        short.extend(from: few, now: now, calendar: calendar)
        let before = short.days.map(\.place)
        let isSwapped = short.another(from: few, now: now, calendar: calendar)
        #expect(isSwapped && short.days[0].place == before[1] && Set(short.days.map(\.place)) == Set(before))

        var single = PickPlan()
        let alone = single.another(from: places("saved", 1, .saved), now: now, calendar: calendar)
        let none = single.another(from: [], now: now, calendar: calendar)
        #expect(!alone && !none)
    }

    @Test("An invitation is a handle and nothing else", arguments: [
        ("daijin://add/asha", "asha"), ("DAIJIN://ADD/Asha_9", "asha_9"), ("daijin://add/ab", nil), ("daijin://add/asha/more", nil),
        ("daijin://add/asha?next=x", nil), ("daijin://remove/asha", nil), ("https://add/asha", nil), ("daijin://add/a%20sha", nil), ("daijin://add", nil),
    ])
    func invites(text: String, handle: String?) throws {
        let url = try #require(URL(string: text))
        #expect(FriendInvite(url)?.handle == handle)
        if let handle { #expect(FriendInvite(try #require(FriendInvite(handle: handle)).url)?.handle == handle) }
    }

    @Test("A web invitation is one path on the owner's own host, and nothing else on it or on any other", arguments: [
        ("https://daijin.example/add/asha", "asha"), ("HTTPS://Daijin.Example/add/Asha_9", "asha_9"), ("https://daijin.example/add/asha/", "asha"),
        ("https://other.example/add/asha", nil), ("https://www.daijin.example/add/asha", nil), ("https://daijin.example.evil.example/add/asha", nil),
        ("https://daijin.example/add/asha/more", nil), ("https://daijin.example/asha", nil), ("https://daijin.example/add", nil),
        ("https://daijin.example/remove/asha", nil), ("https://daijin.example/add/asha?next=x", nil), ("https://daijin.example/add/asha#x", nil),
        ("https://daijin.example/add/ab", nil), ("https://daijin.example/add/a%20sha", nil), ("https://daijin.example/add/as%2Fha", nil),
        ("https://someone@daijin.example/add/asha", nil), ("https://daijin.example:8443/add/asha", nil), ("http://daijin.example/add/asha", nil),
    ])
    func webInvites(text: String, handle: String?) throws {
        let url = try #require(URL(string: text))
        #expect(FriendInvite(url, host: "daijin.example")?.handle == handle)
        // A build without a page takes none of them.
        #expect(FriendInvite(url) == nil && FriendInvite(url, host: "") == nil)
    }

    @Test("The link in an invitation is there only with a host that is one")
    func webInviteLink() throws {
        let invite = try #require(FriendInvite(handle: "asha_9"))
        let link = try #require(invite.webURL(host: " Daijin.Example "))
        #expect(link.absoluteString == "https://daijin.example/add/asha_9" && FriendInvite(link, host: "daijin.example")?.handle == "asha_9")
        for host in [nil, "", "daijin", "https://daijin.example", "daijin.example/add", "daijin.example:80", "a b.example", "$(DAIJIN_INVITE_HOST)"] {
            #expect(invite.webURL(host: host) == nil, "\(host ?? "none")")
        }
        // The code itself is as it was.
        #expect(FriendInvite(invite.url, host: "daijin.example")?.handle == "asha_9")
    }
}
