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
        let snapshot = WidgetSnapshot(friend: friend(visibleAt: now), memories: [memory(today)], picks: [pick("p", today)])
        let keys = try AmountWords.keys(of: snapshot)
        #expect(keys == ["friend", "memories", "picks", "id", "firstName", "place", "photo", "visibleAt", "monthsAgo", "day", "name", "area"])
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        #expect(snapshot.photos == ["a.jpg", "m.jpg"])
        let left = snapshot.withoutFriends
        #expect(left.photos == ["m.jpg"])
        #expect(!String(decoding: try JSONEncoder().encode(left), as: UTF8.self).contains("Asha"))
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
