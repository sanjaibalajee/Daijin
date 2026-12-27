import Foundation
import Testing
@testable import DaijinCore

@Suite("Notices keep to what the user chose")
struct NoticeChoicesTests {
    private let calendar = Fixture.calendar

    @Test("Over midnight, a reminder moves within its own day", arguments: [
        // Before the quiet ends: when it ends. After it begins: the minute before.
        (6, 30, 8, 0), (0, 0, 8, 0), (22, 0, 21, 59), (23, 45, 21, 59),
        // Any other time stays.
        (8, 0, 8, 0), (12, 15, 12, 15), (21, 59, 21, 59),
    ])
    func overnight(hour: Int, minute: Int, toHour: Int, toMinute: Int) {
        var choices = NoticeChoices()
        choices.quiet = .suggested
        let moved = choices.moved(Fixture.date(16, hour, minute), calendar: calendar)
        #expect(moved == Fixture.date(16, toHour, toMinute))
        #expect(moved.map { choices.isQuiet(at: $0, calendar: calendar) } == false)
    }

    @Test("Within one day, it waits until the quiet ends, and no hours are no hours")
    func daytime() {
        var choices = NoticeChoices()
        #expect(choices.moved(Fixture.date(16, 3), calendar: calendar) == Fixture.date(16, 3))
        choices.quiet = .init(start: 13 * 60, end: 15 * 60 + 30)
        #expect(choices.moved(Fixture.date(16, 14), calendar: calendar) == Fixture.date(16, 15, 30))
        #expect(choices.moved(Fixture.date(16, 12, 59), calendar: calendar) == Fixture.date(16, 12, 59))
        choices.quiet = .init(start: 600, end: 600)
        #expect(!choices.isQuiet(at: Fixture.date(16, 10), calendar: calendar))
        // To midnight sharp.
        choices.quiet = .init(start: 20 * 60, end: 0)
        #expect(choices.moved(Fixture.date(16, 23), calendar: calendar) == Fixture.date(16, 19, 59))
        #expect(!choices.isQuiet(at: Fixture.date(16, 0), calendar: calendar))
        // From midnight on.
        choices.quiet = .init(start: 0, end: 7 * 60)
        #expect(choices.moved(Fixture.date(16, 0, 30), calendar: calendar) == Fixture.date(16, 7))
    }

    @Test("Each kind goes off by itself and is remembered")
    func kinds() throws {
        let name = "notices-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(NoticeChoices.load(from: defaults).kindsOn == NoticeChoices.Kind.allCases)
        var choices = NoticeChoices()
        choices[.paws] = false
        choices.quiet = .suggested
        choices.save(to: defaults)
        #expect(NoticeChoices.load(from: defaults) == choices && choices.kindsOn.count == NoticeChoices.Kind.allCases.count - 1)
        NoticeChoices.forget(in: defaults)
        #expect(NoticeChoices.load(from: defaults) == NoticeChoices())
        #expect(SocialActivity.Kind.planAnswered(.in).notice == .plans && SocialActivity.Kind.friend.notice == .requests)
    }
}

@Suite("Who sees a new photo follows the user's defaults")
struct AudienceDefaultsTests {
    private func store(_ change: (inout AudienceDefaults) -> Void) async throws -> JournalStore {
        let store = try await JournalStore.fixture()
        var defaults = AudienceDefaults()
        change(&defaults)
        store.audienceDefaults = defaults
        return store
    }

    private func shoot(_ store: JournalStore, at place: Place?, audience: Visit.Audience? = nil) async throws -> Visit {
        try await store.addVisit(at: place?.id, startedAt: Fixture.date(15), origin: .photo, audience: audience, moment: Spots.photo(UUID().uuidString), now: Fixture.now)
    }

    private func isShared(_ visit: Visit, at place: Place) -> Bool { SharePolicy.shares(visit, at: place, sharingSince: nil, now: Fixture.now) }

    @Test("A new photo gets it, and sharing goes by it")
    func newPhotos() async throws {
        let store = try await store {
            $0.set(.onlyMe, at: .cafe)
            $0.set(.friends, at: .brewery)
        }
        #expect(isShared(try await shoot(store, at: Spots.kiosk), at: Spots.kiosk) == false)
        #expect(isShared(try await shoot(store, at: Spots.brewery), at: Spots.brewery))
        #expect(isShared(try await shoot(store, at: Spots.tiffin), at: Spots.tiffin))
        // The user's word for one photo comes first.
        #expect(isShared(try await shoot(store, at: Spots.kiosk, audience: .friends), at: Spots.kiosk))
        // A place nobody knows yet is nobody else's business.
        #expect(try await shoot(store, at: nil).audience == .onlyMe)
    }

    @Test("Earlier photos stay as they are")
    func earlier() async throws {
        let store = try await JournalStore.fixture()
        let cafe = try await shoot(store, at: Spots.kiosk), bar = try await shoot(store, at: Spots.brewery)
        store.audienceDefaults.set(.onlyMe, at: .cafe)
        store.audienceDefaults.set(.friends, at: .brewery)
        #expect(try await store.visit(cafe.id) == cafe)
        #expect(try await store.visit(bar.id) == bar)
        // Moved to another place, an old photo never gets more eyes than before.
        let moved = try await store.setPlace(Spots.brewery.id, for: cafe.id, now: Fixture.now)
        #expect(!isShared(moved, at: Spots.brewery))
    }

    @Test("A corrected place can only make it more private")
    func corrected() async throws {
        let store = try await store { $0.set(.friends, at: .brewery) }
        let visit = try await shoot(store, at: Spots.brewery)
        #expect(visit.audience == .friends)
        store.audienceDefaults.set(.onlyMe, at: .restaurant)
        #expect(try await store.setPlace(Spots.tiffin.id, for: visit.id, now: Fixture.now).audience == .onlyMe)
    }

    @Test("Close friends lies between the two")
    func closeFriends() async throws {
        let store = try await store {
            $0.set(.friends, at: .brewery)
            $0.set(.closeFriends, at: .restaurant)
        }
        let visit = try await shoot(store, at: Spots.brewery)
        #expect(try await store.setPlace(Spots.tiffin.id, for: visit.id, now: Fixture.now).audience == .closeFriends)
        #expect(try await store.setPlace(Spots.brewery.id, for: visit.id, now: Fixture.now).audience == .closeFriends)
    }

    @Test("A payment without a photo carries no choice, and takes it with the photo")
    func barePayment() async throws {
        let store = try await store { $0.set(.onlyMe, at: .cafe) }
        let bare = try await store.addVisit(id: .init("pay.1"), at: Spots.kiosk.id, startedAt: Fixture.date(16, 17), origin: .payment, now: Fixture.now)
        #expect(!bare.isAudienceChosen && bare.isUntouched)
        let shot = try await store.addPhoto(Spots.photo("later"), to: bare.id, at: Spots.kiosk.id, note: "", calendar: Fixture.calendar, now: Fixture.now)
        #expect(shot.audience == .onlyMe && shot.isAudienceChosen)
    }

    @Test("It is remembered, and Daijin's own answer needs no note")
    func remembered() throws {
        let name = "audience-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var audience = AudienceDefaults()
        audience.set(.friends, at: .cafe)
        #expect(audience.isEmpty)
        audience.set(.onlyMe, at: .cafe)
        audience.save(to: defaults)
        #expect(AudienceDefaults.load(from: defaults) == audience)
        let newer = try JSONDecoder().decode(AudienceDefaults.self, from: Data(#"{"cafe":"someone-new","teahouse":"friends"}"#.utf8))
        #expect(newer.audience(at: .cafe) == .friends)
    }
}

@Suite("A report says how much, never what")
struct ProblemReportTests {
    private let trouble = ProblemReport.Trouble(kind: .crash, day: Fixture.date(15), version: "0.1.0", signal: 11, exception: 1)

    private func report(_ counts: ProblemReport.Counts = .init(), troubles: [ProblemReport.Trouble] = []) -> ProblemReport {
        ProblemReport(
            version: "0.1.0 (1)", model: "iPhone17,1", system: "26.2", isSample: false, sources: [.wallet, .email], isSignedIn: true, counts: counts,
            troubles: troubles
        )
    }

    @Test("Nothing of a full journal and ledger is in it")
    func nothingPrivate() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        try await journal.addVisit(
            at: Spots.kiosk.id, startedAt: Fixture.date(15), note: "Filter coffee", origin: .photo, moment: Spots.photo("shot"), with: ["Asha"], now: Fixture.now
        )
        try await ledger.add(paise: 98_765, merchant: "Kaapi Kiosk")
        var counts = ProblemReport.Counts()
        counts.visits = try await journal.visits().count
        counts.places = try await journal.places().count
        counts.entries = try await ledger.entryCount()
        let text = report(counts, troubles: [trouble]).text
        for word in ["₹", "987", "Kaapi", "Kiosk", "Mylapore", "Asha", "coffee", "Axis", "shot"] { #expect(!text.contains(word), "\(word)") }
        #expect(AmountWords.found(in: text.split { !$0.isLetter }.map(String.init)).isEmpty)
        #expect(text.contains("Visits 1") && text.contains("Payments 1") && text.contains("iPhone17,1, iOS 26.2"))
        #expect(text.contains("Crash on 2026-12-15, 0.1.0, exception 1, signal 11"))
    }

    @Test("It has no field for an amount, a place, a name or a text")
    func fields() throws {
        let keys = try AmountWords.keys(of: report(troubles: [trouble]))
        #expect(AmountWords.found(in: keys).isEmpty)
        #expect(keys == [
            "version", "model", "system", "isSample", "sources", "isSignedIn", "counts", "troubles",
            "visits", "photos", "places", "entries", "waitingInReview", "friends", "kind", "day", "signal", "exception",
        ])
    }

    @Test("What comes from outside is cut to a version's letters")
    func cleaned() {
        let odd = ProblemReport.Trouble(kind: .hang, day: Fixture.date(15), version: "1.0\n₹500 at Kaapi; क", seconds: 3.2)
        let text = report(troubles: [odd]).text
        #expect(!text.contains("₹") && !text.contains("क") && !text.contains(";") && text.contains("4 s"))
        #expect(ProblemReport(version: String(repeating: "9", count: 500), model: "", system: "", isSample: true, sources: [], isSignedIn: false, counts: .init(), troubles: []).version.count == 40)
    }

    @Test("Only lately, and only a few")
    func kept() {
        let days = (0..<30).map { ProblemReport.Trouble(kind: .hang, day: Fixture.now - Double($0) * 86_400, version: "1") }
        let old = ProblemReport.Trouble(kind: .crash, day: Fixture.now - 90 * 86_400, version: "1")
        let kept = ProblemReport.Trouble.kept(days + days + [old], now: Fixture.now)
        #expect(kept.count == 10 && kept.first == days[0] && !kept.contains(old))
    }
}

@Suite("Settings and answers are found by any of their words")
struct WordSearchTests {
    @Test("Beginnings of words, in any order, without accents")
    func finds() {
        #expect(WordSearch.finds("dar mod", in: ["Appearance", "dark light mode"]))
        #expect(WordSearch.finds("CAFE", in: ["Café"]))
        #expect(WordSearch.finds("wi-fi", in: ["Full-size photos over Wi-Fi only"]))
        #expect(!WordSearch.finds("ark", in: ["dark"]))
        #expect(!WordSearch.finds("dark blue", in: ["dark"]))
        #expect(WordSearch.finds("  ", in: []))
    }

    @Test("Names come before other words")
    func order() {
        let found = WordSearch.matches("back", in: ["Restore", "Back up"], name: \.self) { $0 == "Restore" ? ["bring back"] : [] }
        #expect(found == ["Back up", "Restore"])
    }

    @Test("Only a visit's photo has a thumbnail to stand in for it")
    func thumbs() {
        #expect(SocialPaths.thumb(ofPhoto: "u/v-abc123.jpg") == "u/v-abc123-t.jpg")
        for path in ["u/v-abc123-t.jpg", "u/avatar-abc123.jpg", "sample-1.jpg", "u/v.png"] { #expect(SocialPaths.thumb(ofPhoto: path) == nil, "\(path)") }
    }
}
