import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("A visit added by hand, and a photo taken off one (made-up places only)")
struct HandVisitTests {
    private func add(_ journal: JournalStore, _ place: Place = Spots.tiffin, at date: Date, latest: Date = Fixture.now) async throws -> JournalStore.AddedByHand {
        try await journal.addByHand(at: place, startedAt: date, latest: latest, now: Fixture.now)
    }

    private func paid(_ ledger: LedgerStore, _ item: String, at date: Date) async throws -> LedgerEntry.ID {
        guard case .created(let id) = try await ledger.ingest(
            MatchingTests.candidate(item, source: .sms, paise: -640_00, merchant: "MANGO TREE RESTAURANT", at: date, exact: true)
        ) else { throw LedgerError.entryNotFound }
        return id
    }

    // MARK: - "I was here"

    @Test("It is a visit like any other, never later than now, and brings its place into the journal")
    func added() async throws {
        let journal = try JournalStore.inMemory(kind: .personal, now: Fixture.now)
        let visit = try await add(journal, at: Fixture.date(12, 20)).visit
        #expect(visit.origin == .manual && visit.moment == nil && visit.startedAt == Fixture.date(12, 20) && visit.placeID == Spots.tiffin.id)
        #expect(try await journal.visit(visit.id) == visit, "The origin survives the file")
        #expect(try await add(journal, Spots.kiosk, at: Fixture.date(20)).visit.startedAt == Fixture.now)
        #expect(try await journal.mapPins().map(\.visitCount) == [1, 1])
        #expect(try await journal.lastVisit(asOf: Fixture.now)?.place.id == Spots.kiosk.id)
        let export = try await journal.export(now: Fixture.now)
        #expect(try AmountWords.found(in: AmountWords.keys(of: export)).isEmpty)
    }

    @Test("Without a photo no friend gets it, and on its day it can still have one")
    func photo() async throws {
        let journal = try await JournalStore.fixture()
        let today = try await add(journal, at: Fixture.date(16, 9)).visit
        let before = try await add(journal, at: Fixture.date(15, 9)).visit
        #expect(!SharePolicy.shares(today, at: Spots.tiffin, sharingSince: nil, now: Fixture.now))
        #expect(today.canStillBePhotographed(on: Fixture.now, calendar: Fixture.calendar))
        #expect(!before.canStillBePhotographed(on: Fixture.now, calendar: Fixture.calendar))
        let soon = today.startedAt + 3600
        #expect(try await journal.addedByHand(at: Spots.tiffin.id, around: soon, calendar: Fixture.calendar)?.id == today.id)
        #expect(try await journal.addedByHand(at: Spots.kiosk.id, around: soon, calendar: Fixture.calendar) == nil)
        #expect(try await journal.addedByHand(at: Spots.tiffin.id, around: today.startedAt + 4 * 3600, calendar: Fixture.calendar) == nil)
        let kept = try await journal.addPhoto(
            Spots.photo(at: Fixture.now), to: today.id, at: Spots.tiffin.id, note: "", calendar: Fixture.calendar, now: Fixture.now
        )
        #expect(try await journal.addedByHand(at: Spots.tiffin.id, around: Fixture.now, calendar: Fixture.calendar) == nil, "It has its photo now")
        #expect(kept.origin == .manual && SharePolicy.shares(kept, at: Spots.tiffin, sharingSince: nil, now: Fixture.now))
    }

    @Test("A visit there from around then is the same one, and one of another hour or place isn't")
    func twice() async throws {
        let journal = try await JournalStore.fixture()
        let first = try await add(journal, at: Fixture.date(15, 13))
        #expect(first.undo?.removesVisit == true)
        let again = try await add(journal, at: Fixture.date(15, 13, 20))
        #expect(again.visit.id == first.visit.id && again.undo == nil)
        #expect(try await add(journal, at: Fixture.date(15, 14)).undo != nil)
        #expect(try await add(journal, Spots.kiosk, at: Fixture.date(15, 13)).undo != nil)
        #expect(try await journal.visits().count == 3)
    }

    @Test("A payment's own row there within three hours is the visit")
    func paymentFirst() async throws {
        let journal = try await JournalStore.fixture()
        let bare = try await journal.addVisit(at: Spots.tiffin.id, startedAt: Fixture.date(15, 13), origin: .payment, now: Fixture.now)
        let said = try await add(journal, at: Fixture.date(15, 15))
        #expect(said.visit.id == bare.id && said.undo == nil)
        #expect(try await add(journal, at: Fixture.date(15, 17)).undo != nil)
    }

    @Test("It stays without a payment, and gets the one from up to three hours before or after")
    func keeper() async throws {
        for (hour, belongs) in [(11, true), (13, true), (16, true), (9, false), (18, false)] {
            let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
            let visit = try await add(journal, at: Fixture.date(15, 14)).visit
            try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now)
            #expect(try await journal.visits().map(\.id) == [visit.id])
            let entry = try await paid(ledger, "s1", at: Fixture.date(15, hour))
            try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now)
            #expect(try await ledger.visitLinks().first { $0.visitID == visit.id }?.entryID == (belongs ? entry : nil), "Paid at \(hour)")
            #expect(try await journal.visit(visit.id)?.origin == .manual)
        }
    }

    @Test("Undo leaves nothing of it, also once it had its payment")
    func undo() async throws {
        let journal = try await JournalStore.fixture(), ledger = try await LedgerStore.fixture()
        let entry = try await paid(ledger, "s1", at: Fixture.date(15, 13))
        let added = try await add(journal, at: Fixture.date(15, 14))
        try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now)
        #expect(try await ledger.visitLinks().map(\.entryID) == [entry])
        try await journal.undo(try #require(added.undo), now: Fixture.now)
        try await JournalKeeper.run(journal: journal, ledger: ledger, now: Fixture.now)
        #expect(try await journal.visit(added.visit.id) == nil)
        #expect(try await ledger.visitLinks().filter { $0.visitID == added.visit.id }.isEmpty)
    }

    @Test("What the user wrote on it since is never undone")
    func undoTooLate() async throws {
        let journal = try await JournalStore.fixture()
        let added = try await add(journal, at: Fixture.date(15, 14))
        try await journal.setNote("Pongal", for: added.visit.id, now: Fixture.now + 5)
        let undo = try #require(added.undo)
        await #expect(throws: JournalError.changedSinceUndo) { try await journal.undo(undo, now: Fixture.now + 6) }
        #expect(try await journal.visit(added.visit.id)?.note == "Pongal")
    }

    @Test("A journal from before keeps its visits as they were")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "v3.companions")
        try queue.write { db in
            for (id, origin) in [("a", "photo"), ("b", "payment")] {
                try db.execute(sql: """
                    INSERT INTO visit (id, startedAt, note, origin, audience, audienceChosen, createdAt, updatedAt)
                    VALUES (?, '2026-01-02 10:00:00.000', '', ?, 'onlyMe', 0, '2026-01-02 10:00:00.000', '2026-01-02 10:00:00.000')
                    """, arguments: [id, origin])
            }
        }
        try JournalSchema.migrator.migrate(queue)
        #expect(try queue.read { db in try Visit.order(Column("id")).fetchAll(db) }.map(\.origin) == [.photo, .payment])
    }

    // MARK: - Without its photo

    private func shoot(_ journal: JournalStore, at date: Date = Fixture.date(16, 9)) async throws -> Visit {
        try await journal.addVisit(
            at: Spots.tiffin.id, startedAt: date, note: "Dosa", origin: .photo, moment: Spots.photo("mine", at: date), with: ["Asha"], now: date
        )
    }

    @Test("The visit stays as it was, friends lose it, and undo brings the photo back")
    func removing() async throws {
        let journal = try await JournalStore.fixture()
        let visit = try await shoot(journal)
        #expect(SharePolicy.shares(visit, at: Spots.tiffin, sharingSince: nil, now: Fixture.now))
        let undo = try await journal.removePhoto(from: visit.id, now: Fixture.now)
        #expect(!undo.removesVisit && undo.visitID == visit.id)
        let left = try #require(try await journal.visit(visit.id))
        #expect(left.moment == nil && left.note == "Dosa" && !left.isDeleted && left.origin == .photo)
        #expect(!SharePolicy.shares(left, at: Spots.tiffin, sharingSince: nil, now: Fixture.now))
        #expect(try await journal.companions(at: visit.id).map(\.name) == ["Asha"])
        await #expect(throws: JournalError.visitNotFound) { try await journal.removePhoto(from: visit.id, now: Fixture.now) }

        try await journal.undo(undo, now: Fixture.now + 3)
        #expect(try await journal.visit(visit.id)?.moment == visit.moment)
        #expect(try await journal.filesToSweep(discardedBefore: .distantFuture).isEmpty)
    }

    @Test("Once its files were named for removal, or another photo is there, the old one stays gone")
    func removedForGood() async throws {
        let journal = try await JournalStore.fixture()
        let visit = try await shoot(journal)
        let swept = try await journal.removePhoto(from: visit.id, now: Fixture.now)
        #expect(try await journal.filesToSweep(discardedBefore: Fixture.now + 1) == ["mine.heic", "mine.thumb.heic"])
        await #expect(throws: JournalError.changedSinceUndo) { try await journal.undo(swept, now: Fixture.now + 2) }

        let other = try await JournalStore.fixture()
        let second = try await shoot(other)
        let replaced = try await other.removePhoto(from: second.id, now: Fixture.now)
        let new = Spots.photo("new", at: Fixture.now)
        try await other.addPhoto(new, to: second.id, at: Spots.tiffin.id, note: "Dosa", calendar: Fixture.calendar, now: Fixture.now + 1)
        await #expect(throws: JournalError.changedSinceUndo) { try await other.undo(replaced, now: Fixture.now + 2) }
        #expect(try await other.visit(second.id)?.moment == new)
    }

    @Test("A photo is taken again on its day only, and the old files go")
    func retake() async throws {
        let journal = try await JournalStore.fixture()
        let today = try await shoot(journal), new = Spots.photo("new", at: Fixture.now)
        #expect(today.canStillBeRetaken(on: Fixture.now, calendar: Fixture.calendar))
        let kept = try await journal.addPhoto(
            new, to: today.id, at: Spots.tiffin.id, note: "Dosa", isRetake: true, calendar: Fixture.calendar, now: Fixture.now
        )
        #expect(kept.moment == new && kept.id == today.id && kept.startedAt == today.startedAt)
        #expect(try await journal.companions(at: today.id).map(\.name) == ["Asha"])
        #expect(try await journal.filesToSweep(discardedBefore: .distantFuture) == ["mine.heic", "mine.thumb.heic"])

        let before = try await JournalStore.fixture()
        let yesterday = try await shoot(before, at: Fixture.date(15, 9))
        #expect(!yesterday.canStillBeRetaken(on: Fixture.now, calendar: Fixture.calendar))
        await #expect(throws: JournalError.visitNotFound) {
            try await before.addPhoto(new, to: yesterday.id, at: Spots.tiffin.id, note: "", isRetake: true, calendar: Fixture.calendar, now: Fixture.now)
        }
        #expect(try await before.visit(yesterday.id)?.moment == yesterday.moment)
    }
}

@Suite("A code held up to the scanner (made-up people only)")
struct ScannedCodeTests {
    @Test("Only this build's invitations are taken, and never the user's own")
    func reading() throws {
        let asha = try #require(FriendInvite(handle: "asha"))
        #expect(ScannedCode("daijin://add/asha", own: "ilango") == .invite(asha))
        #expect(ScannedCode(" https://daijin.example/add/asha\n", host: "daijin.example") == .invite(asha))
        #expect(ScannedCode("daijin://add/Ilango", own: "ilango") == .own)
        for text in ["", "asha", "https://daijin.example/add/asha", "upi://pay?pa=shop@bank", "daijin://visit/a1", "daijin://add/asha?x=1", "WIFI:S:cafe;;"] {
            #expect(ScannedCode(text) == .other, "\(text)")
        }
    }
}
