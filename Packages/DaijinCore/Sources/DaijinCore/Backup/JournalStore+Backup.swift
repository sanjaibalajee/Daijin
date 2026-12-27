import Foundation
import GRDB

extension JournalStore {
    /// Writes a copy of the journal for a backup. What the user deleted stays
    /// behind: only that a visit was deleted goes along, or its payment would
    /// make it again. So do the half hours after a payment, which know where a
    /// tap was.
    func copyForBackup(to url: URL) async throws {
        guard kind == .personal else { throw BackupError.notPersonal }
        let path = url.path(percentEncoded: false)
        try await writer.vacuum(into: path)
        let copy = try JournalStore(url: url, kind: .personal)
        try await copy.writer.write { db in
            try db.execute(sql: """
                DELETE FROM captureWindow;
                DELETE FROM discardedFile;
                DELETE FROM visitCompanion WHERE visitID IN (SELECT id FROM visit WHERE deletedAt IS NOT NULL);
                UPDATE visit SET placeID = NULL, note = '', fileName = NULL, thumbName = NULL, pixelWidth = NULL, pixelHeight = NULL,
                    byteCount = NULL, sha256 = NULL, takenAt = NULL, lens = NULL, photoLatitude = NULL, photoLongitude = NULL,
                    photoAccuracy = NULL, sweptAt = COALESCE(sweptAt, deletedAt)
                    WHERE deletedAt IS NOT NULL;
                """)
            try Self.dropStrayCompanions(db)
        }
        // Without this the deleted text could still stand in the file's free pages.
        try await copy.writer.vacuum()
        try copy.writer.close()
    }

    /// The rows of a journal that came out of a backup, brought up to this
    /// Daijin's shape.
    static func rows(inBackupAt url: URL) throws -> BackupRows {
        try BackupRows.inspect(url, JournalSchema.migrator)
        let store: JournalStore
        do {
            store = try JournalStore(url: url, kind: .personal)
        } catch JournalError.wrongJournalKind {
            throw BackupError.sample
        } catch is DatabaseError {
            throw BackupError.damaged
        }
        defer { try? store.writer.close() }
        let rows = try store.writer.read { db in try BackupRows(db) }
        for table in ["place", "visit"] where rows[table].contains(where: { $0.text("id")?.hasPrefix(DemoJournal.prefix) != false }) { throw BackupError.sample }
        for name in photoNames(in: rows) {
            if name.hasPrefix(Moment.samplePrefix) { throw BackupError.sample }
            guard Backup.isPhotoName(name) else { throw BackupError.damaged }
        }
        return rows
    }

    /// The files of every visit that wasn't deleted.
    static func photoNames(in rows: BackupRows) -> Set<String> { photoNames(of: rows["visit"].filter { $0.text("deletedAt") == nil }) }

    private static func photoNames(of visits: [BackupRows.Values]) -> Set<String> {
        Set(visits.flatMap { [$0.text("fileName"), $0.text("thumbName")].compactMap(\.self) })
    }

    /// Which files a backup has to bring: those of the visits that aren't here,
    /// and those that are named here and gone.
    func photosToBring(from rows: BackupRows, replacing: Bool, isThere: (String) -> Bool) async throws -> Set<String> {
        let names = Self.photoNames(in: rows)
        guard !replacing else { return names.filter { !isThere($0) } }
        let live = try await visits()
        let here = Set(live.map(\.id.rawValue)), named = Set(live.compactMap(\.moment).flatMap { [$0.fileName, $0.thumbName] })
        let new = Self.photoNames(of: rows["visit"].filter { $0.text("deletedAt") == nil && !here.contains($0.text("id") ?? "") })
        return names.filter { (new.contains($0) || named.contains($0)) && !isThere($0) }
    }

    struct Restored {
        var visitCount = 0
        /// Files that belonged to what was replaced, and that nothing names now.
        var obsoleteFiles: Set<String> = []
    }

    /// Puts a backup's rows into this journal, all of them in one step.
    ///
    /// Nothing is doubled: a visit is known by its identifier, a starter place
    /// and an Apple place also by theirs, and a person by their name. What is
    /// here already stays as it is.
    ///
    /// - Parameters:
    ///   - replacing: Removes everything that was here first.
    ///   - hasPayment: Whether the ledger has the payment a visit was made from.
    static func take(
        _ rows: BackupRows, replacing: Bool, hasPayment: (Visit.ID) throws -> Bool, now: Date, _ db: Database
    ) throws -> Restored {
        var restored = Restored()
        if replacing {
            restored.obsoleteFiles = Set(try String.fetchAll(db, sql: """
                SELECT fileName FROM visit WHERE fileName IS NOT NULL UNION SELECT thumbName FROM visit WHERE thumbName IS NOT NULL
                UNION SELECT name FROM discardedFile
                """)).subtracting(photoNames(in: rows))
            try JournalSchema.deleteAllRecords(db)
        }

        // Places, and what each is called here.
        var known: [String: String] = [:]
        for place in try Row.fetchAll(db, sql: "SELECT id, seedID, appleID FROM place") {
            let id: String = place["id"]
            known["id\(id)"] = id
            if let seed: String = place["seedID"] { known["seed\(seed)"] = id }
            if let apple: String = place["appleID"] { known["apple\(apple)"] = id }
        }
        var places: [String: String] = [:]
        for place in rows["place"] {
            guard let id = place.text("id") else { throw BackupError.damaged }
            if let here = known["id\(id)"] ?? place.text("seedID").flatMap({ known["seed\($0)"] }) ?? place.text("appleID").flatMap({ known["apple\($0)"] }) {
                places[id] = here
            } else {
                guard try BackupRows.insert(place, into: "place", db) else { throw BackupError.damaged }
                places[id] = id
            }
        }

        // Visits. Here, whether each was deleted.
        let here = Dictionary(
            try Row.fetchAll(db, sql: "SELECT id, deletedAt IS NOT NULL AS isGone FROM visit").map { ($0["id"] as String, $0["isGone"] as Bool) },
            uniquingKeysWith: { first, _ in first }
        )
        var added: Set<String> = []
        for old in rows["visit"] {
            guard let id = old.text("id") else { throw BackupError.damaged }
            var visit = old.pointing("placeID", by: places)
            let isGone = visit.text("deletedAt") != nil
            if let wasDeleted = here[id] {
                guard wasDeleted, !isGone else { continue }
                // Deleted here since. It comes back to the user, and not to
                // friends, who lost it when it was deleted.
                try db.execute(sql: "DELETE FROM visit WHERE id = ?", arguments: [id])
                visit["audience"] = Visit.Audience.onlyMe.rawValue.databaseValue
                visit["forCloseFriends"] = false.databaseValue
                visit["audienceChosen"] = true.databaseValue
                visit["updatedAt"] = now.databaseValue
            } else if !isGone, id.hasPrefix(Visit.adopted(from: .init("")).rawValue), try !hasPayment(.init(id)) {
                // Made from a payment that isn't here. Touched, it is the
                // user's, or `JournalKeeper` would take it away again; should
                // the payment come later, the keeper ties the two.
                visit["updatedAt"] = now.databaseValue
            }
            guard try BackupRows.insert(visit, into: "visit", db) else { throw BackupError.damaged }
            if !isGone { added.insert(id) }
        }
        restored.visitCount = added.count
        for name in photoNames(of: rows["visit"].filter { added.contains($0.text("id") ?? "") }) {
            try db.execute(sql: "DELETE FROM discardedFile WHERE name = ?", arguments: [name])
        }

        // Who was there. One name is one person, whatever number they had.
        var people: [String: String] = [:]
        for person in rows["companion"] {
            guard let id = person.text("id"), let key = person.text("key") else { throw BackupError.damaged }
            try BackupRows.insert(person, into: "companion", db)
            people[id] = try String.fetchOne(db, sql: "SELECT id FROM companion WHERE key = ?", arguments: [key]) ?? id
        }
        for tie in rows["visitCompanion"] where added.contains(tie.text("visitID") ?? "") {
            try BackupRows.insert(tie.pointing("companionID", by: people), into: "visitCompanion", db)
        }
        try dropStrayCompanions(db)

        for table in ["savedPlace", "shopPlace"] {
            for row in rows[table] { try BackupRows.insert(row.pointing("placeID", by: places), into: table, db) }
        }
        try BackupRows.carryOthers(
            of: rows, besides: ["place", "visit", "companion", "visitCompanion", "savedPlace", "shopPlace", "captureWindow", "discardedFile"], db
        ) { $0.pointing("placeID", by: places) }
        return restored
    }
}

extension BackupRows {
    /// Tables this file doesn't name, added since it was written. Their rows
    /// come along as they are, and one that points at nothing is left out.
    static func carryOthers(
        of rows: BackupRows, besides handled: Set<String>, _ db: Database, changing change: (Values) -> Values
    ) throws {
        let here = Set(try names(db))
        var left = rows.tables.filter { here.contains($0.key) && !handled.contains($0.key) }.sorted { $0.key < $1.key }
            .flatMap { table, rows in rows.map { (table: table, row: change($0)) } }
        // Twice, for one that points at a row further down.
        for _ in 0..<2 {
            left = left.filter { one in
                do { try insert(one.row, into: one.table, db) } catch { return true }
                return false
            }
        }
    }
}
