import Foundation
import GRDB
import Testing
@testable import DaijinCore

/// One iPhone: a journal, a ledger and a folder of photos, all made up.
private struct Phone {
    let journal: JournalStore
    let ledger: LedgerStore
    let photos: URL

    init(_ folder: URL, _ name: String) throws {
        let own = folder.appending(path: name, directoryHint: .isDirectory)
        photos = own.appending(path: "Moments", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        journal = try JournalStore(url: own.appending(path: "journal.sqlite"), kind: .personal, now: Fixture.now)
        ledger = try LedgerStore(url: own.appending(path: "ledger.sqlite"), kind: .personal, now: Fixture.now)
    }

    /// A visit with both of its files.
    @discardableResult
    func shoot(_ id: Visit.ID, at place: Place, on date: Date, note: String = "Filter coffee", with names: [String] = [], bytes: Int = 5_000) async throws -> Moment {
        let stem = UUID().uuidString
        var moment = Spots.photo(stem, at: date, where: Spots.mylapore)
        moment.byteCount = bytes
        try Self.noise(bytes).write(to: photos.appending(path: moment.fileName))
        try Self.noise(300).write(to: photos.appending(path: moment.thumbName))
        let kept = try await journal.upsertPlace(place)
        try await journal.addVisit(id: id, at: kept.id, startedAt: date, note: note, origin: .photo, moment: moment, with: names, now: Fixture.now)
        return moment
    }

    static func noise(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255) }) }

    var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: photos.path(percentEncoded: false))) ?? []) }
    func bytes(_ name: String) -> Data? { try? Data(contentsOf: photos.appending(path: name)) }

    /// Everything readable, for telling that nothing changed.
    func everything() async throws -> (JournalExport, LedgerExport, Set<String>) {
        (try await journal.export(now: Fixture.now), try await ledger.export(now: Fixture.now), files)
    }

    @discardableResult
    func write(_ file: URL, money: Bool = false, password: String? = nil, settings: BackupSettings = .init()) async throws -> BackupContents {
        try await Backup.write(
            .init(journal: journal, ledger: money ? ledger : nil, photos: photos, settings: settings, appVersion: "1.2"),
            to: file, password: password, rounds: 1_000, now: Fixture.now
        )
    }

    @discardableResult
    func take(_ file: URL, _ way: Backup.Way = .merge, money: Bool = false, password: String? = nil) async throws -> Backup.Outcome {
        let checked = try await Backup.check(file, password: password)
        return try await Backup.restore(checked, way, withMoney: money, into: journal, ledger, photos: photos, now: Fixture.now)
    }
}

@Suite("A backup comes back whole, or not at all")
struct BackupTests {
    private func withPhones(_ body: (Phone, Phone, URL) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "daijin-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(try Phone(folder, "old"), try Phone(folder, "new"), folder.appending(path: "mine.daijinbackup"))
    }

    /// Two visits with photos, one place to go to, a shop that was named, and a card payment.
    private func fill(_ phone: Phone) async throws -> LedgerEntry.ID {
        try await phone.shoot(.init("first"), at: Spots.kiosk, on: Fixture.date(14, 9), with: ["Asha", "Ravi"])
        try await phone.shoot(.init("second"), at: Spots.tiffin, on: Fixture.date(15, 13), note: "Dosa", with: ["Asha"])
        try await phone.journal.upsertPlace(Spots.brewery)
        try await phone.journal.savePlace(Spots.brewery.id, now: Fixture.now)
        try await phone.journal.rememberShop("kaapi kiosk", at: Spots.kiosk.id, now: Fixture.now)
        // What the user made of a trip goes along with its visits.
        try await phone.journal.writer.write { db in
            try TripLookRow(tripID: .init("first"), startedAt: Fixture.date(14, 9), name: "Long weekend", coverID: .init("second"), changedAt: Fixture.now).insert(db)
        }
        try await phone.ledger.saveAccount(Fixture.card)
        let entry = try await phone.ledger.add(paise: 12_345, merchant: "Kaapi Kiosk", at: Fixture.date(14, 9))
        try await phone.ledger.linkVisit(.init("first"), to: entry, now: Fixture.now)
        try await phone.ledger.setWeeklyLimit(.inr(paise: 500_000))
        return entry
    }

    // MARK: - Round trip

    @Test("Everything arrives on a new iPhone, with and without a password", arguments: [nil, "naan & chai", "ஒரு நீண்ட கடவுச்சொல்"])
    func roundTrip(password: String?) async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            var settings = BackupSettings()
            settings.look = "dark"
            settings.notices = NoticeChoices()
            settings.notices?.quiet = .suggested
            settings.homeTowns = [.init("IN/Chennai")]
            settings.town = .init("IN/Pune")
            let written = try await old.write(file, money: true, password: password, settings: settings)

            #expect(try Backup.needsPassword(at: file) == (password != nil))
            let checked = try await Backup.check(file, password: password)
            #expect(checked.contents == written && checked.settings == settings)
            #expect(written.visitCount == 2 && written.photoCount == 2 && written.companionCount == 2 && written.savedCount == 1)
            #expect(written.paymentCount == 1 && written.missingPhotoCount == 0 && written.firstVisitAt == Fixture.date(14, 9))
            #expect(try await new.journal.visits().isEmpty, "Looking changes nothing")

            let outcome = try await new.take(file, .replace, money: true, password: password)
            #expect(outcome.visitCount == 2 && outcome.paymentCount == 1)
            let before = try await old.everything(), after = try await new.everything()
            #expect(before.0 == after.0)
            #expect(before.1 == after.1)
            #expect(before.2 == after.2 && after.2.count == 4)
            for name in before.2 { #expect(old.bytes(name) == new.bytes(name)) }
            #expect(try await new.ledger.weeklyLimit() == .inr(paise: 500_000))
        }
    }

    @Test("Without the tick there is no money in it, and the ledger there isn't touched")
    func withoutMoney() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await new.ledger.saveAccount(Fixture.card)
            try await new.ledger.add(paise: 700, at: Fixture.date(10))
            let ledger = try await new.ledger.export(now: Fixture.now)
            #expect(try await old.write(file).hasMoney == false)
            #expect(try Data(contentsOf: file).range(of: Data("ledgerEntry".utf8)) == nil)
            // Asked for anyway, there is still none.
            #expect(try await new.take(file, .replace, money: true).paymentCount == 0)
            #expect(try await new.ledger.export(now: Fixture.now) == ledger)
            #expect(try await new.journal.visits().count == 2)
        }
    }

    @Test("A photo larger than one piece, and one that is gone")
    func largeAndMissing() async throws {
        try await withPhones { old, new, file in
            let large = try await old.shoot(.init("large"), at: Spots.kiosk, on: Fixture.date(14), bytes: 2 * BackupWriter.pieceSize + 17)
            let lost = try await old.shoot(.init("lost"), at: Spots.kiosk, on: Fixture.date(15))
            try FileManager.default.removeItem(at: old.photos.appending(path: lost.fileName))
            let contents = try await old.write(file)
            #expect(contents.photoCount == 1 && contents.missingPhotoCount == 1)
            try await new.take(file)
            #expect(new.bytes(large.fileName) == old.bytes(large.fileName))
            #expect(try await new.journal.visits().count == 2)
            #expect(new.files.count == 3)
        }
    }

    @Test("What was deleted stays out, and so does where a tap was")
    func deleted() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.journal.openWindow(CaptureWindow(sourceItemID: "secret-tap", openedAt: Fixture.date(16, 17), coordinate: Spots.mylapore, accuracy: 5))
            try await old.journal.setNote("Something private", for: .init("second"), now: Fixture.now)
            _ = try await old.journal.deleteVisit(.init("second"), now: Fixture.now)
            #expect(try await old.write(file).visitCount == 1)
            let bytes = try Data(contentsOf: file)
            for text in ["Something private", "secret-tap", "Ravi's"] { #expect(bytes.range(of: Data(text.utf8)) == nil) }
            try await new.take(file)
            #expect(try await new.journal.visits().map(\.id.rawValue) == ["first"])
            // Known as deleted, so its payment doesn't make it again.
            #expect(try await new.journal.visit(.init("second"))?.isDeleted == true)
            #expect(new.files.count == 2)
        }
    }

    // MARK: - Files that must not be taken

    @Test("The wrong password, or none, opens nothing")
    func wrongPassword() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            try await old.write(file, password: "right")
            await #expect(throws: BackupError.wrongPassword) { try await Backup.check(file, password: "Right") }
            await #expect(throws: BackupError.passwordNeeded) { try await Backup.check(file) }
            await #expect(throws: BackupError.passwordNeeded) { try await Backup.check(file, password: "") }
            // Nothing readable is left lying in it.
            let bytes = try Data(contentsOf: file)
            for text in ["SQLite format 3", "Kaapi", "Asha", "contents.json"] { #expect(bytes.range(of: Data(text.utf8)) == nil) }
            // One letter typed in two ways is one password.
            try await old.write(file, password: "caf\u{E9}")
            _ = try await Backup.check(file, password: "cafe\u{301}")
        }
    }

    @Test("Cut short anywhere, it is refused", arguments: [nil, "secret"])
    func truncated(password: String?) async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file, password: password)
            let whole = try Data(contentsOf: file), before = try await new.everything()
            let cuts = [0, 5, 9, BackupHeader.length - 1, BackupHeader.length, BackupHeader.length + 3, whole.count / 2, whole.count - 1]
            for count in cuts {
                try whole.prefix(count).write(to: file)
                await #expect(throws: BackupError.self, "Cut at \(count)") { try await new.take(file, .replace, password: password) }
            }
            // And longer than it was.
            try (whole + Data([0])).write(to: file)
            await #expect(throws: BackupError.damaged) { try await new.take(file, .replace, password: password) }
            #expect(try await new.everything() == before)
        }
    }

    @Test("One changed byte anywhere is found", arguments: [nil, "secret"])
    func altered(password: String?) async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file, password: password)
            let whole = try Data(contentsOf: file), before = try await new.everything()
            // The header's flag, rounds, salt and check, a length, and all through the rest.
            let places = [10, 13, 20, 60, 80, 90] + stride(from: 200, to: whole.count, by: whole.count / 25) + [whole.count - 1]
            for place in places {
                var changed = whole
                changed[place] ^= 0x01
                try changed.write(to: file)
                await #expect(throws: BackupError.self, "Changed at \(place)") { try await new.take(file, .replace, password: password) }
            }
            #expect(try await new.everything() == before)
        }
    }

    @Test("Changed between looking and bringing back, nothing happens")
    func changedMeanwhile() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file)
            try await new.shoot(.init("mine"), at: Spots.garage, on: Fixture.date(12))
            let checked = try await Backup.check(file), before = try await new.everything()
            var bytes = try Data(contentsOf: file)
            bytes[bytes.count - 40] ^= 0xFF
            try bytes.write(to: file)
            await #expect(throws: BackupError.damaged) {
                try await Backup.restore(checked, .replace, withMoney: false, into: new.journal, new.ledger, photos: new.photos, now: Fixture.now)
            }
            #expect(try await new.everything() == before)
            try await old.write(file)
            await #expect(throws: BackupError.damaged) {
                try await Backup.restore(checked, .replace, withMoney: false, into: new.journal, new.ledger, photos: new.photos, now: Fixture.now)
            }
            #expect(try await new.everything() == before)
        }
    }

    @Test("A newer version says so, and another file is no backup")
    func otherFiles() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            try await old.write(file)
            var bytes = try Data(contentsOf: file)
            bytes[9] = 2
            try bytes.write(to: file)
            #expect(throws: BackupError.newerVersion) { try Backup.needsPassword(at: file) }
            await #expect(throws: BackupError.newerVersion) { try await Backup.check(file) }
            try Data("Just a note about lunch, long enough to be read as one".utf8).write(to: file)
            await #expect(throws: BackupError.notABackup) { try await Backup.check(file) }
        }
    }

    @Test("A journal from a newer Daijin is refused by its own steps")
    func newerJournal() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            try await old.journal.writer.write { db in
                try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99.later')")
            }
            // Written by that newer one, which knows the step.
            let copy = file.deletingLastPathComponent().appending(path: "copy.sqlite")
            try await old.journal.writer.vacuum(into: copy.path(percentEncoded: false))
            #expect(throws: BackupError.newerVersion) { try JournalStore.rows(inBackupAt: copy) }
        }
    }

    @Test("A ledger from before an account could be taken back still opens")
    func olderLedger() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "ledger.sqlite")
        let old = try DatabaseQueue(path: url.path(percentEncoded: false))
        try LedgerSchema.migrator.migrate(old, upTo: "v11.answers")
        try old.write { db in
            try LedgerInfo(kind: .personal, createdAt: Fixture.now).insert(db)
            try LedgerSchema.insertEssentials(db, now: Fixture.now)
            try Fixture.card.insert(db)
        }
        try old.close()
        let rows = try LedgerStore.rows(inBackupAt: url).rows
        #expect(rows["account"].contains { $0.text("id") == Fixture.card.id.rawValue })
        #expect(rows["refusedAccount"].isEmpty)
    }

    @Test("What the user took back is still theirs to answer after a backup")
    func takenBack() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            let hint = AccountHint(issuer: .hsbc, instrument: .card, digits: "9876")
            let made = Account(name: "HSBC Credit Card", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.now)
            let undo = try await old.ledger.makeAccounts(
                [made], filing: [AccountFiling(hint: hint, source: .email, sourceScope: "mailbox", accountID: made.id)], now: Fixture.now
            )
            try await old.ledger.undo(undo)
            try await old.write(file, money: true)
            try await new.take(file, .replace, money: true)
            #expect(try await new.ledger.writer.read { try RefusedAccount.fetchAll($0) }.map(\.hint) == [hint])
        }
    }

    @Test("A name that is a path is no photo")
    func names() {
        let id = UUID().uuidString
        for name in ["\(id).heic", "\(id).thumb.heic", "\(id).jpeg"] { #expect(Backup.isPhotoName(name)) }
        for name in ["../\(id).heic", "\(id)/a.heic", "\(id).sqlite", "\(id).thumb.thumb.heic", "\(id).other.heic", "journal.sqlite", "", ".", "\(id)", "sample-1.jpg"] {
            #expect(!Backup.isPhotoName(name), "\(name)")
        }
    }

    // MARK: - The sample

    @Test("The sample can't be backed up, and nothing comes back into it")
    func sampleStaysOut() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file, money: true)
            let demo = try JournalStore.inMemory(kind: .demo, now: Fixture.now), ledger = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
            await #expect(throws: BackupError.notPersonal) {
                try await Backup.write(.init(journal: demo, ledger: nil, photos: new.photos, settings: .init(), appVersion: "1"), to: file.appendingPathExtension("2"))
            }
            await #expect(throws: BackupError.notPersonal) {
                try await Backup.write(.init(journal: old.journal, ledger: ledger, photos: new.photos, settings: .init(), appVersion: "1"), to: file.appendingPathExtension("2"))
            }
            let checked = try await Backup.check(file)
            await #expect(throws: BackupError.notPersonal) {
                try await Backup.restore(checked, .merge, withMoney: false, into: demo, new.ledger, photos: new.photos)
            }
            await #expect(throws: BackupError.notPersonal) {
                try await Backup.restore(checked, .merge, withMoney: true, into: new.journal, ledger, photos: new.photos)
            }
            #expect(try await demo.visits().isEmpty)
            #expect(try await new.journal.visits().isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("2").path(percentEncoded: false)))
        }
    }

    @Test("Sample rows dressed up as the user's own are refused")
    func sampleInDisguise() async throws {
        try await withPhones { old, _, file in
            try await old.journal.upsertPlace(Spots.kiosk)
            try await old.journal.addVisit(id: .init("demo.visit.1"), at: Spots.kiosk.id, startedAt: Fixture.date(14), origin: .photo, now: Fixture.now)
            await #expect(throws: BackupError.sample) { try await old.write(file) }
            let demo = file.deletingLastPathComponent().appending(path: "demo.sqlite")
            _ = try JournalStore(url: demo, kind: .demo, now: Fixture.now)
            #expect(throws: BackupError.sample) { try JournalStore.rows(inBackupAt: demo) }
            _ = try LedgerStore(url: demo.appendingPathExtension("2"), kind: .demo, now: Fixture.now)
            #expect(throws: BackupError.sample) { try LedgerStore.rows(inBackupAt: demo.appendingPathExtension("2")) }
        }
    }

    // MARK: - Beside what is here

    @Test("Adding twice doubles nothing")
    func mergingTwice() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file, money: true)
            try await new.shoot(.init("mine"), at: Spots.garage, on: Fixture.date(12), with: ["Asha"])
            #expect(try await new.take(file, money: true) == .init(visitCount: 2, paymentCount: 1, obsoleteFiles: []))
            let once = try await new.everything()
            #expect(once.0.visits.count == 3 && once.2.count == 6)
            #expect(try await new.journal.companions().map(\.companion.name) == ["Asha", "Ravi"])
            #expect(try await new.take(file, money: true) == .init(visitCount: 0, paymentCount: 0, obsoleteFiles: []))
            #expect(try await new.everything() == once)
            // Into the very journal it was made of, too.
            let own = try await old.everything()
            #expect(try await old.take(file, money: true).visitCount == 0)
            #expect(try await old.everything() == own)
        }
    }

    @Test("What was changed here since stays, and what was deleted comes back for the user alone")
    func localChanges() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            // For close friends is for somebody too, and they lost it.
            try await old.journal.setAudience(.closeFriends, for: .init("second"), now: Fixture.now)
            try await old.write(file)
            try await old.journal.setNote("Two coffees", for: .init("first"), now: Fixture.now)
            _ = try await old.journal.deleteVisit(.init("second"), now: Fixture.now)
            let gone = try await old.journal.filesToSweep(discardedBefore: Fixture.now + 1)
            for name in gone { try FileManager.default.removeItem(at: old.photos.appending(path: name)) }
            try await old.journal.didSweep(gone)
            #expect(old.files.count == 2)

            #expect(try await old.take(file).visitCount == 1)
            #expect(try await old.journal.visit(.init("first"))?.note == "Two coffees")
            let back = try #require(try await old.journal.visit(.init("second")))
            #expect(!back.isDeleted && back.note == "Dosa" && back.audience == .onlyMe && back.isAudienceChosen)
            #expect(try await old.journal.companions(at: .init("second")).map(\.name) == ["Asha"])
            #expect(old.files.count == 4)
            #expect(try await old.journal.filesToSweep(discardedBefore: Fixture.now + 60).isEmpty, "Its files aren't swept again")
        }
    }

    enum Since: CaseIterable { case onlyMe, closeFriends, deleted, photoRemoved, noted }

    @Test("Replacing never shows a visit to more people than see it here now", arguments: Since.allCases)
    func staysPrivate(since: Since) async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            try await old.write(file)
            let first = Visit.ID("first"), later = Fixture.now + 60
            #expect(try await old.journal.visit(first)?.audience == .friends)
            switch since {
            case .onlyMe: try await old.journal.setAudience(.onlyMe, for: first, now: later)
            case .closeFriends: try await old.journal.setAudience(.closeFriends, for: first, now: later)
            case .deleted: _ = try await old.journal.deleteVisit(first, now: later)
            case .photoRemoved: _ = try await old.journal.removePhoto(from: first, now: later)
            case .noted: try await old.journal.setNote("Two coffees", for: first, now: later)
            }
            try await old.take(file, .replace)
            let back = try #require(try await old.journal.visit(first))
            #expect(!back.isDeleted && back.moment != nil && back.note == "Filter coffee")
            switch since {
            case .onlyMe: #expect(back.audience == .onlyMe && back.isAudienceChosen && back.audienceChosenAt == later)
            case .closeFriends: #expect(back.audience == .closeFriends && back.isAudienceChosen && back.audienceChosenAt == later)
            // Not the user's word for this visit, so nothing later may take it for one.
            case .deleted, .photoRemoved: #expect(back.audience == .onlyMe && back.isAudienceChosen && back.audienceChosenAt == nil)
            case .noted: #expect(back.audience == .friends && !back.isAudienceChosen)
            }
            #expect(try await old.journal.visit(.init("second"))?.audience == .friends)
        }
    }

    @Test("A visit that was private in the backup stays so, whoever sees it here")
    func privateInBackup() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            try await old.journal.setAudience(.onlyMe, for: .init("first"), now: Fixture.now)
            try await old.write(file)
            try await old.journal.setAudience(.friends, for: .init("first"), now: Fixture.now + 60)
            try await old.take(file, .replace)
            #expect(try await old.journal.visit(.init("first"))?.audience == .onlyMe)
        }
    }

    @Test("The clock of a visit, when its audience was chosen, and the shops that never ask come along")
    func newerColumns() async throws {
        try await withPhones { old, new, file in
            try await old.journal.upsertPlace(Spots.kiosk)
            try await old.journal.addVisit(
                id: .init("away"), at: Spots.kiosk.id, startedAt: Fixture.date(14), origin: .photo, audience: .onlyMe, utcOffset: 28_800, now: Fixture.now
            )
            try await old.journal.neverAsk(at: "Temple Road Chemists", now: Fixture.now)
            try await old.write(file)
            try await new.take(file)
            let visit = try #require(try await new.journal.visit(.init("away")))
            #expect(visit.utcOffset == 28_800 && visit.audienceChosenAt == Fixture.now)
            #expect(try await new.journal.quietShops() == old.journal.quietShops())
            #expect(try await new.journal.quietShops().count == 1)
        }
    }

    @Test("Once a mailbox was read, the iPhone's own backup has no payments, and the app can say so")
    func leftOutOfDeviceBackups() async throws {
        let vault = try LedgerVault.inMemory(now: Fixture.now)
        #expect(try await vault.isLeftOutOfDeviceBackups() == false)
        try await vault.personal.connectSource(.email, scope: "scope-1", label: "someone@example.com", now: Fixture.now)
        #expect(try await vault.isLeftOutOfDeviceBackups())
    }

    @Test("A visit added by hand comes back as one")
    func byHand() async throws {
        try await withPhones { old, new, file in
            let visit = try await old.journal.addByHand(at: Spots.kiosk, startedAt: Fixture.date(14, 9), latest: Fixture.now, now: Fixture.now).visit
            try await old.write(file)
            try await new.take(file)
            #expect(try await new.journal.visit(visit.id)?.origin == .manual)
        }
    }

    @Test("A photo whose file was lost here comes back")
    func lostFile() async throws {
        try await withPhones { old, _, file in
            let moment = try await old.shoot(.init("first"), at: Spots.kiosk, on: Fixture.date(14))
            let bytes = old.bytes(moment.fileName)
            try await old.write(file)
            try FileManager.default.removeItem(at: old.photos.appending(path: moment.fileName))
            #expect(try await old.take(file).visitCount == 0)
            #expect(old.bytes(moment.fileName) == bytes)
        }
    }

    @Test("Replacing names the photos that nothing shows any more")
    func replacing() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.write(file)
            let mine = try await new.shoot(.init("mine"), at: Spots.garage, on: Fixture.date(12))
            let outcome = try await new.take(file, .replace)
            #expect(outcome.obsoleteFiles == [mine.fileName, mine.thumbName])
            #expect(try await new.journal.export(now: Fixture.now) == old.journal.export(now: Fixture.now))
        }
    }

    @Test("A place known by another identifier here is one place")
    func samePlace() async throws {
        try await withPhones { old, new, file in
            func seed(_ id: String) -> Place {
                Place(id: .init(id), name: "Kaapi Kiosk", coordinate: Spots.mylapore, neighbourhood: "Mylapore", category: .cafe, origin: .seed("che_1"), createdAt: Fixture.date(1))
            }
            try await old.shoot(.init("theirs"), at: seed("old-id"), on: Fixture.date(14))
            try await old.journal.savePlace(.init("old-id"), now: Fixture.now)
            try await new.shoot(.init("mine"), at: seed("new-id"), on: Fixture.date(15))
            try await old.write(file)
            try await new.take(file)
            #expect(try await new.journal.places().map(\.id.rawValue) == ["new-id"])
            #expect(try await new.journal.visit(.init("theirs"))?.placeID == .init("new-id"))
            #expect(try await new.journal.savedPlaces().map(\.id.rawValue) == ["new-id"])
        }
    }

    // MARK: - Money beside money

    @Test("The same card on two iPhones is one card, and the same bank message one payment")
    func ledgersMeet() async throws {
        try await withPhones { old, new, file in
            func bankMessage(_ entry: LedgerEntry.ID, _ item: String) -> PaymentObservation {
                PaymentObservation(
                    entryID: entry, source: .email, transport: .gmail, sourceScope: "mailbox", sourceItemID: item, amount: .inr(paise: -25_000),
                    merchantText: "Corner shop", status: .confirmed, eventAt: Fixture.date(14), receivedAt: Fixture.date(14), parserVersion: "test.1"
                )
            }
            func card(_ id: String) -> Account {
                Account(id: .init(id), name: "Axis \(id)", kind: .creditCard, issuer: .axis, lastFour: "0027", createdAt: Fixture.date(1))
            }
            try await old.ledger.saveAccount(card("old"))
            try await new.ledger.saveAccount(card("new"))
            // On both: one message. On the old one alone: another payment. On
            // both, typed in: two that look alike.
            for (phone, account) in [(old, "old"), (new, "new")] {
                let entry = try await phone.ledger.insertRaw(.purchase, .confirmed, amount: .inr(paise: -25_000), account: .init(account), at: Fixture.date(14))
                try await phone.ledger.attach(bankMessage(entry, "message-1"), now: Fixture.now)
                try await phone.ledger.add(paise: 9_900, merchant: "Tea stall", account: .init(account), at: Fixture.date(13, account == "old" ? 9 : 10))
            }
            try await old.ledger.add(paise: 4_200, merchant: "Bakery", account: .init("old"), at: Fixture.date(12))
            try await old.write(file, money: true)

            #expect(try await new.take(file, money: true).paymentCount == 2)
            #expect(try await new.ledger.accounts().filter { $0.kind == .creditCard }.map(\.id.rawValue) == ["new"])
            let entries = try await new.ledger.writer.read { try LedgerEntry.fetchAll($0) }
            #expect(entries.map(\.amountMinor).sorted() == [-25_000, -9_900, -9_900, -4_200])
            #expect(entries.allSatisfy { $0.accountID == .init("new") })
            let asked = try await new.ledger.writer.read { try EntryLink.fetchAll($0) }
            #expect(asked.count == 1 && asked.first?.kind == .possibleDuplicate && asked.first?.state == .open)
            // Again, nothing is new and nothing is asked twice.
            #expect(try await new.take(file, money: true).paymentCount == 0)
            #expect(try await new.ledger.writer.read { try EntryLink.fetchCount($0) } == 1)
        }
    }

    @Test("A payment deleted here that a backup brings back is heard of again")
    func deletedPaymentIsBack() async throws {
        try await withPhones { phone, _, file in
            try await phone.ledger.saveAccount(Fixture.card)
            guard case .created(let id) = try await phone.ledger.ingest(MatchingTests.candidate("e", reference: "612345678901")) else { Issue.record(); return }
            try await phone.write(file, money: true)
            _ = try await phone.ledger.delete(id, now: Fixture.now)
            #expect(try await phone.take(file, money: true).paymentCount == 1)
            #expect(try await phone.ledger.export().deletedPayments.isEmpty)
            let message = MatchingTests.candidate("s", source: .sms, reference: "612345678901", at: Fixture.date(15, 13, 1))
            #expect(try await phone.ledger.ingest(message) == .attached(id))
        }
    }

    @Test("Connections stay behind: they name a mailbox")
    func connections() async throws {
        try await withPhones { old, new, file in
            _ = try await fill(old)
            try await old.ledger.connectSource(.email, scope: "scope-1", label: "someone@example.com", now: Fixture.now)
            try await old.write(file, money: true)
            #expect(try Data(contentsOf: file).range(of: Data("someone@example.com".utf8)) == nil)
            try await new.take(file, .replace, money: true)
            #expect(try await new.ledger.sourceConnection(.email) == nil)
        }
    }

    @Test("A visit made from a payment is neither lost nor doubled")
    func adopted() async throws {
        try await withPhones { old, new, file in
            try await old.journal.upsertPlace(Spots.kiosk)
            try await old.ledger.saveAccount(Fixture.card)
            let entry = try await old.ledger.add(paise: 12_000, merchant: "Kaapi Kiosk", category: SpendingCategory.cafes, at: Fixture.date(14, 9))
            let id = Visit.adopted(from: entry)
            try await old.journal.addVisit(id: id, at: Spots.kiosk.id, startedAt: Fixture.date(14, 9), origin: .payment, now: Fixture.date(14, 10))
            try await old.ledger.linkVisit(id, to: entry, now: Fixture.now)
            try await old.write(file, money: true)

            // Without its payment it has to look like the user's, or the keeper takes it away.
            try await new.take(file)
            try await JournalKeeper.run(journal: new.journal, ledger: new.ledger, now: Fixture.now)
            #expect(try await new.journal.visits().map(\.id) == [id])
            // The money later, and still one.
            try await new.take(file, money: true)
            try await JournalKeeper.run(journal: new.journal, ledger: new.ledger, now: Fixture.now)
            #expect(try await new.journal.visits().count == 1)
            #expect(try await new.ledger.visitLinks().map(\.entryID) == [entry])
        }
    }

    @Test("Called off, no file is left")
    func cancelled() async throws {
        try await withPhones { old, _, file in
            _ = try await fill(old)
            let work = Task { try await old.write(file) }
            work.cancel()
            await #expect(throws: (any Error).self) { try await work.value }
            #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        }
    }

    @Test("Settings an older or newer Daijin wrote are read as far as they are known")
    func settings() throws {
        let text = #"{"look":"dark","something":"else","notices":{"off":["paws","telepathy"],"quiet":{"start":1320,"end":480}}}"#
        let settings = try JSONDecoder().decode(BackupSettings.self, from: Data(text.utf8))
        #expect(settings.look == "dark" && settings.notices?[.paws] == false && settings.notices?[.notes] == true && settings.audience == nil)
        #expect(try String(decoding: JSONEncoder().encode(settings.notices), as: UTF8.self).contains("telepathy"))
    }
}
