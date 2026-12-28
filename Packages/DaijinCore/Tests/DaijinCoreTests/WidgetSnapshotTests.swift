import Foundation
import Testing
@testable import DaijinCore

@Suite("What the widget shows (made-up people and places only)")
struct WidgetSnapshotTests {
    private let calendar = Fixture.calendar
    private let now = Fixture.now
    private var today: Date { calendar.startOfDay(for: now) }

    private func friend(visibleAt: Date) -> WidgetSnapshot.FriendVisit {
        .init(id: .init("v1"), firstName: "Asha", place: "Kaapi Kiosk", photo: "a.jpg", visibleAt: visibleAt)
    }

    private func memory(_ day: Date) -> WidgetSnapshot.Memory {
        .init(id: .init("own"), monthsAgo: 12, place: "Kaapi Kiosk", photo: "m.jpg", day: day)
    }

    private func earlier(_ day: Date) -> WidgetSnapshot.Earlier {
        .init(id: .init("v0"), firstName: "Asha", place: "Kaapi Kiosk", photo: "e.jpg", visitedAt: now - 60 * 86_400, isTogether: false, day: day)
    }

    private func pick(_ id: String, _ day: Date) -> WidgetSnapshot.Pick {
        .init(id: .init(id), name: "Mango Tree Tiffin Room", area: "Mylapore", day: day)
    }

    @Test("The first that applies: a friend, a memory, the pick, the cat")
    func order() {
        var snapshot = WidgetSnapshot(friend: friend(visibleAt: now - 60), memories: [memory(today)], picks: [pick("p", today)])
        #expect(snapshot.content(at: now, calendar: calendar) == .friend(friend(visibleAt: now - 60)))
        snapshot = snapshot.withoutFriends
        #expect(snapshot.content(at: now, calendar: calendar) == .memory(memory(today)))
        snapshot.memories = []
        #expect(snapshot.content(at: now, calendar: calendar) == .pick(pick("p", today)))
        snapshot.picks = []
        #expect(snapshot.content(at: now, calendar: calendar) == .cat)
    }

    @Test("A day with nothing else looks back at a friend's visit instead of the bare cat, and only that day")
    func quietDay() {
        var snapshot = WidgetSnapshot(picks: [pick("p", today)], earlier: [earlier(today), earlier(today + 86_400)])
        #expect(snapshot.content(at: now, calendar: calendar) == .pick(pick("p", today)))
        #expect(snapshot.content(at: now + 86_400, calendar: calendar) == .earlier(earlier(today + 86_400)))
        #expect(snapshot.content(at: now + 2 * 86_400, calendar: calendar) == .cat)
        snapshot.friend = friend(visibleAt: now - 60)
        #expect(snapshot.content(at: now, calendar: calendar) == .friend(friend(visibleAt: now - 60)))
        #expect(WidgetSnapshot.Content.earlier(earlier(today)).link == .friendVisit(.init("v0")))
        // Their own widgets stay as they were chosen.
        #expect(WidgetSnapshot(earlier: [earlier(today)]).content(.memories, at: now, calendar: calendar) == .cat)
        #expect(WidgetSnapshot(earlier: [earlier(today)]).hasFriends && snapshot.withoutFriends.earlier.isEmpty)
    }

    @Test("When a friend was there, by its month alone, and with the year once that is another")
    func earlierWords() throws {
        let locale = Locale(identifier: "en_IN")
        func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date { try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))) }
        let now = try date(2026, 12, 28)
        #expect(EarlierWords.when(try date(2026, 12, 2), now: now, calendar: calendar, locale: locale) == "this month")
        #expect(EarlierWords.when(try date(2026, 10, 9), now: now, calendar: calendar, locale: locale) == "in October")
        #expect(EarlierWords.when(try date(2025, 12, 28), now: now, calendar: calendar, locale: locale) == "in December 2025")
        #expect(EarlierWords.here("Asha", isTogether: false, try date(2026, 10, 9), now: now, calendar: calendar, locale: locale) == "Asha was here in October")
        #expect(EarlierWords.here("Asha", isTogether: true, try date(2026, 10, 9), now: now, calendar: calendar, locale: locale) == "You and Asha were here in October")
    }

    @Test("A friend's visit shows from the moment friends may see it, for two days")
    func freshness() {
        let snapshot = WidgetSnapshot(friend: friend(visibleAt: now))
        #expect(snapshot.content(at: now - 1, calendar: calendar) == .cat)
        #expect(snapshot.content(at: now, calendar: calendar) != .cat)
        #expect(snapshot.content(at: now + WidgetSnapshot.freshness - 1, calendar: calendar) != .cat)
        #expect(snapshot.content(at: now + WidgetSnapshot.freshness, calendar: calendar) == .cat)
    }

    @Test("A week ahead without the app: the friend until they are old news, each day's own, then the cat")
    func turns() throws {
        func day(_ offset: Int) throws -> Date { try #require(calendar.date(byAdding: .day, value: offset, to: today)) }
        let visit = friend(visibleAt: now - 86_400)
        let snapshot = WidgetSnapshot(
            friend: visit, memories: [memory(try day(3))],
            picks: try (0..<5).map { pick("p\($0)", try day($0)) }
        )
        let turns = snapshot.turns(from: now, calendar: calendar)
        #expect(turns.map(\.date) == [now, now + 86_400, try day(2), try day(3), try day(4), try day(5)])
        #expect(turns.map(\.content) == [
            .friend(visit), .pick(pick("p1", try day(1))), .pick(pick("p2", try day(2))), .memory(memory(try day(3))),
            .pick(pick("p4", try day(4))), .cat,
        ])
        // With nothing to say there is one turn, and nothing to wake up for.
        #expect(WidgetSnapshot().turns(from: now, calendar: calendar) == [.init(date: now, content: .cat)])
    }

    private func item(_ id: String, by author: String, visibleAt: Date, photo: String? = "u/p.jpg", isHidden: Bool = false) -> FeedItem {
        FeedItem(
            visit: SharedVisit(
                id: .init(id), userID: .init(author), placeID: .init("place"), visitedAt: visibleAt - 7_200, visibleAt: visibleAt,
                photoPath: photo, updatedAt: visibleAt, isHidden: isHidden
            ),
            author: SocialProfile(id: .init(author), handle: author, displayName: author.capitalized),
            place: SharedPlace(id: .init("place"), reference: PlaceReference(Spots.kiosk)), isPawedByMe: false
        )
    }

    @Test("Only a friend's visit that friends can see, and nobody blocked or muted")
    func candidates() {
        let feed = [
            item("old", by: "asha", visibleAt: now - 3_600), item("new", by: "asha", visibleAt: now - 60),
            item("waiting", by: "asha", visibleAt: now + 60), item("bare", by: "asha", visibleAt: now - 5, photo: nil),
            item("hidden", by: "asha", visibleAt: now - 5, isHidden: true), item("stale", by: "asha", visibleAt: now - 3 * 86_400),
            item("muted", by: "kabir", visibleAt: now - 5), item("stranger", by: "nikhil", visibleAt: now - 5),
        ]
        let shown = WidgetSnapshot.candidates(in: feed, friends: [.init("asha"), .init("kabir")], leavingOut: [.init("kabir")], now: now)
        #expect(shown.map(\.id.rawValue) == ["new", "old"])
        #expect(WidgetSnapshot.candidates(in: feed, friends: [], now: now).isEmpty)
    }

    @Test("The file has no field for an amount, and signing out leaves nothing of friends")
    func file() throws {
        var near = memory(today + 86_400)
        near.photo = "n.jpg"
        let snapshot = WidgetSnapshot(
            friend: friend(visibleAt: now), memories: [memory(today)], picks: [pick("p", today)], around: [near],
            own: own, friends: [.init(id: .init("asha"), firstName: "Asha", visit: friend(visibleAt: now)), .init(id: .init("kabir"), firstName: "Kabir")],
            earlier: [earlier(today)]
        )
        let keys = try AmountWords.keys(of: snapshot)
        #expect(keys == [
            "friend", "memories", "picks", "around", "own", "friends", "visit", "earlier", "visitedAt", "isTogether",
            "id", "firstName", "place", "photo", "visibleAt", "monthsAgo", "day", "name", "area", "startedAt",
        ])
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        #expect(snapshot.photos == ["a.jpg", "e.jpg", "m.jpg", "n.jpg", "o.jpg"] && snapshot.hasFriends)
        let left = snapshot.withoutFriends
        #expect(left.photos == ["m.jpg", "n.jpg", "o.jpg"] && !left.hasFriends)
        #expect(!String(decoding: try JSONEncoder().encode(left), as: UTF8.self).contains("Asha"))
    }

    // MARK: - What a widget was set to

    private var own: WidgetSnapshot.Own { .init(id: .init("newest"), place: "Kaapi Kiosk", photo: "o.jpg", startedAt: now - 86_400) }

    @Test("A file from before there were choices still opens, and shows what it did")
    func olderFile() throws {
        let old = Data(#"{"memories":[],"picks":[{"id":"p","name":"Mango Tree Tiffin Room","day":0}]}"#.utf8)
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: old)
        #expect(snapshot.picks.count == 1 && snapshot.around.isEmpty && snapshot.own == nil && snapshot.friends.isEmpty && snapshot.earlier.isEmpty)
        #expect(snapshot.content(.memories, at: now, calendar: calendar) == .cat)
    }

    @Test("Memories: this day, then this week, then the user's newest, and never a friend or a pick")
    func memoriesOnly() {
        var snapshot = WidgetSnapshot(friend: friend(visibleAt: now - 60), memories: [memory(today)], picks: [pick("p", today)], own: own)
        func shown() -> WidgetSnapshot.Content { snapshot.content(.memories, at: now, calendar: calendar) }
        #expect(shown() == .memory(memory(today)))
        snapshot.around = snapshot.memories
        snapshot.memories = []
        #expect(shown() == .memory(memory(today)))
        snapshot.around = []
        #expect(shown() == .own(own))
        #expect(WidgetSnapshot.Content.own(own).link == .visit(.init("newest")))
        #expect(snapshot.turns(.memories, from: now, calendar: calendar) == [.init(date: now, content: .own(own))])
        snapshot.own = nil
        #expect(shown() == .cat)
    }

    @Test("One friend: their visit for a week, then the cat, and never anybody else")
    func oneFriend() {
        let visit = friend(visibleAt: now - 3 * 86_400)
        let snapshot = WidgetSnapshot(
            friend: friend(visibleAt: now - 60), memories: [memory(today)],
            friends: [.init(id: .init("asha"), firstName: "Asha", visit: visit), .init(id: .init("kabir"), firstName: "Kabir")]
        )
        let asha = WidgetChoice.friend(.init("asha"))
        #expect(snapshot.content(asha, at: now, calendar: calendar) == .friend(visit))
        #expect(snapshot.turns(asha, from: now, calendar: calendar) == [
            .init(date: now, content: .friend(visit)), .init(date: now + 4 * 86_400, content: .cat),
        ])
        // Nothing of theirs yet, and somebody who is a friend no more, or muted.
        for id in ["kabir", "nikhil"] { #expect(snapshot.content(.friend(.init(id)), at: now, calendar: calendar) == .cat) }
        #expect(snapshot.withoutFriends.content(asha, at: now, calendar: calendar) == .cat)
    }

    @Test("Each friend's newest is kept: those a widget is about first, and only a few others")
    func newestByFriend() {
        let names = (1...9).map { "friend\($0)" }
        let feed = names.enumerated().flatMap { index, name in
            [item("\(name).new", by: name, visibleAt: now - Double(index + 1) * 3_600), item("\(name).old", by: name, visibleAt: now - Double(index + 30) * 3_600)]
        }
        let all = WidgetSnapshot.candidates(in: feed, friends: Set(names.map { SocialProfile.ID($0) }), now: now, freshFor: WidgetSnapshot.friendFreshness)
        #expect(all.count == 18)
        let kept = WidgetSnapshot.newestByFriend(all, asked: [.init("friend9")])
        #expect(kept.map(\.id.rawValue) == ["friend9.new"] + (1...WidgetSnapshot.friendsWithPhoto).map { "friend\($0).new" })
    }

    @Test("The user's newest is one every friend may see, and never from the last two hours")
    func newestOwn() {
        func visit(_ id: String, _ date: Date, audience: Visit.Audience = .friends, photo: Moment? = Spots.photo("x", at: Fixture.date(1))) -> Visit {
            Visit(id: .init(id), placeID: nil, startedAt: date, origin: .photo, audience: audience, moment: photo, createdAt: date)
        }
        let visits = [
            visit("old", now - 3 * 86_400), visit("shown", now - 7_200), visit("fresh", now - 7_199),
            visit("mine", now - 9_000, audience: .onlyMe), visit("close", now - 9_000, audience: .closeFriends), visit("bare", now - 8_000, photo: nil),
            // Taken just now, whatever time the visit was given.
            visit("moved", now - 8_000, photo: Spots.photo("y", at: now - 60)),
        ]
        #expect(WidgetSnapshot.newestOwn(in: visits, now: now)?.id.rawValue == "shown")
        #expect(WidgetSnapshot.newestOwn(in: [], now: now) == nil)
    }

    @Test("A choice is kept by its name, and one nobody knows is none")
    func choices() {
        for choice in [WidgetChoice.newest, .memories, .friend(.init("3f.a")), .friend(.init("memories"))] { #expect(WidgetChoice(id: choice.id) == choice) }
        for id in ["", "friend.", "friends", "weather"] { #expect(WidgetChoice(id: id) == nil) }
    }

    @Test("Around this day is within three days of it, the nearest first and the oldest month before that")
    func around() {
        func visit(_ id: String, _ day: Int, month: Int) -> Visit {
            let date = Fixture.date(day, month: month)
            return Visit(id: .init(id), placeID: nil, startedAt: date, origin: .photo, audience: .friends, moment: Spots.photo(id), createdAt: date)
        }
        let near = [visit("three", 13, month: 11), visit("one", 17, month: 11), visit("four", 20, month: 11)]
        #expect(PhotoMemory.findAround(in: near, on: now, calendar: calendar)?.visit.id.rawValue == "one")
        #expect(PhotoMemory.findAround(in: [near[2]], on: now, calendar: calendar) == nil)
        #expect(PhotoMemory.findAround(in: near + [visit("older", 14, month: 9)], on: now, calendar: calendar)?.monthsAgo == 3)
    }

    @Test("A link opens what it names, whatever is in the identifier, and nothing else")
    func links() throws {
        for id in ["6f1c", "seed.blr/12", "a b?c#d%e", "apple.I6380"] {
            for link in [WidgetLink.friendVisit(.init(id)), .visit(.init(id)), .pick(.init(id))] {
                #expect(WidgetLink(link.url) == link)
                #expect(FriendInvite(link.url) == nil)
            }
        }
        let refused = [
            "daijin://add/asha", "daijin://pick", "daijin://pick/", "daijin://pick/a/b", "daijin://pick/a?next=b", "https://pick/a", "daijin://erase/all",
            "daijin://pick/" + String(repeating: "a", count: 201),
        ]
        for text in refused { #expect(WidgetLink(try #require(URL(string: text))) == nil, "\(text)") }
        #expect(WidgetLink(try #require(URL(string: "DAIJIN://Visit/A1"))) == .visit(.init("A1")))
    }

    @Test("A memory is the oldest photo of this day, and only a photo that is still there")
    func memories() {
        func visit(_ id: String, _ date: Date, photo: Bool = true, isDeleted: Bool = false) -> Visit {
            var visit = Visit(
                id: .init(id), placeID: nil, startedAt: date, origin: .photo, audience: .friends, moment: photo ? Spots.photo(id) : nil, createdAt: date
            )
            if isDeleted { visit.deletedAt = date }
            return visit
        }
        let month = Fixture.date(16, 9, month: 11), later = Fixture.date(16, 21, month: 11), quarter = Fixture.date(16, 9, month: 9)
        let recent = [visit("early", month), visit("late", later), visit("other day", Fixture.date(15, 9, month: 11))]
        let found = PhotoMemory.find(in: recent, on: now, calendar: calendar)
        #expect(found?.visit.id.rawValue == "late" && found?.monthsAgo == 1)
        #expect(PhotoMemory.find(in: recent + [visit("older", quarter)], on: now, calendar: calendar)?.monthsAgo == 3)
        let gone = recent + [visit("bare", quarter, photo: false), visit("deleted", quarter, isDeleted: true)]
        #expect(PhotoMemory.find(in: gone, on: now, calendar: calendar)?.monthsAgo == 1)
        #expect(PhotoMemory.find(in: [], on: now, calendar: calendar) == nil)
        #expect([1, 3, 12, 24].map(PhotoMemory.words) == ["A month ago", "3 months ago", "A year ago", "2 years ago"])
    }

    @Test("A month ago is the same date, not the last day of a shorter month, and only 29 February moves")
    func shortMonths() throws {
        func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        }
        func days(_ date: Date) -> PhotoDays {
            PhotoDays([Visit(id: .init("v"), placeID: nil, startedAt: date, origin: .photo, audience: .friends, moment: Spots.photo("v"), createdAt: date)], calendar: calendar)
        }
        let november = days(try date(2026, 11, 30))
        #expect(november.memory(on: try date(2026, 12, 30))?.monthsAgo == 1)
        #expect(november.memory(on: try date(2026, 12, 31)) == nil)
        #expect(november.memory(around: try date(2026, 12, 31))?.monthsAgo == 1)
        #expect(days(try date(2027, 2, 28)).memory(on: try date(2028, 2, 29))?.monthsAgo == 12)
    }

    @Test("Copies made for friends go when their visit is no longer shared; friends' own pictures stay")
    func uploadCopies() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "daijin-copies-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copies = UploadCopies(directory: folder), theirs = folder.appending(path: "Friends/theirs.jpg")
        // No folder yet is no error.
        copies.removeAll(except: [])
        try FileManager.default.createDirectory(at: folder.appending(path: "Friends"), withIntermediateDirectories: true)
        let kept = copies.files(for: "kept.heic"), gone = copies.files(for: "gone.heic")
        #expect(kept.photo != gone.photo && kept.photo != kept.thumb && !kept.photo.lastPathComponent.contains("kept"))
        for file in [kept.photo, kept.thumb, gone.photo, gone.thumb, theirs] { try Data("x".utf8).write(to: file) }
        copies.removeAll(except: ["kept.heic"])
        func isThere(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
        #expect(isThere(kept.photo) && isThere(kept.thumb) && isThere(theirs))
        #expect(!isThere(gone.photo) && !isThere(gone.thumb))
    }

    @Test("The owner's pages show only when they are real addresses")
    func ownerPages() {
        let pages = OwnerPages(policy: "example.org/privacy", terms: " example.org ", support: "help@example.org")
        #expect(pages.policy?.absoluteString == "https://example.org/privacy")
        #expect(pages.terms?.absoluteString == "https://example.org")
        #expect(pages.support?.absoluteString == "mailto:help@example.org")
        // Not set, and what is left when "https://" was typed into a settings file.
        for text in [nil, "", "https:", "example", "javascript:alert(1)", "$(DAIJIN_TERMS_PAGE)"] {
            #expect(OwnerPages(policy: text, terms: text, support: text).isEmpty)
        }
    }
}
