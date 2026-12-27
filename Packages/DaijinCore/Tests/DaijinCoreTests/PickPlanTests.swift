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
