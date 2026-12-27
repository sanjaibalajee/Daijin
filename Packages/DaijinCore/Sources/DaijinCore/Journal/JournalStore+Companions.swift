import Foundation
import GRDB

extension JournalStore {
    // MARK: - Who was there

    /// Everyone named at a visit that is still there, most often first.
    public func companions() async throws -> [CompanionSummary] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT c.*, COUNT(*) AS visitCount, MIN(v.startedAt) AS firstVisitAt, MAX(v.startedAt) AS lastVisitAt
                FROM companion c
                JOIN visitCompanion w ON w.companionID = c.id
                JOIN visit v ON v.id = w.visitID AND v.deletedAt IS NULL
                GROUP BY c.id ORDER BY visitCount DESC, lastVisitAt DESC, c.name, c.id
                """).map { row in
                CompanionSummary(
                    companion: try Companion(row: row), visitCount: row["visitCount"], firstVisitAt: row["firstVisitAt"], lastVisitAt: row["lastVisitAt"]
                )
            }
        }
    }

    /// Who was at one visit, in the order the user named them.
    public func companions(at visitID: Visit.ID) async throws -> [Companion] {
        try await writer.read { db in try Self.companions(at: visitID, db) }
    }

    /// The same for every visit, by name, for searching.
    func companionNames() async throws -> [Visit.ID: [String]] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT w.visitID, c.name FROM visitCompanion w JOIN companion c ON c.id = w.companionID ORDER BY w.position")
            return Dictionary(grouping: rows) { $0["visitID"] as Visit.ID }.mapValues { $0.map { $0["name"] } }
        }
    }

    public func companionPage(_ id: Companion.ID) async throws -> CompanionPage? {
        try await writer.read { db in
            guard let companion = try Companion.fetchOne(db, key: id) else { return nil }
            let visits = try Visit.fetchAll(db, sql: """
                SELECT v.* FROM visit v JOIN visitCompanion w ON w.visitID = v.id
                WHERE w.companionID = ? AND v.deletedAt IS NULL ORDER BY v.startedAt DESC, v.createdAt DESC, v.id
                """, arguments: [id])
            let places = Dictionary(uniqueKeysWithValues: try Place.fetchAll(db).map { ($0.id, $0) })
            let rows = visits.map { JournalRow(visit: $0, place: $0.placeID.flatMap { places[$0] }) }
            let counted = Dictionary(grouping: rows.compactMap(\.place), by: \.id).values.map { Recap.TopPlace(place: $0[0], visitCount: $0.count) }
            return CompanionPage(
                companion: companion, rows: rows,
                places: counted.sorted { ($1.visitCount, $0.place.name, $0.id.rawValue) < ($0.visitCount, $1.place.name, $1.id.rawValue) }
            )
        }
    }

    /// Says who was there, in place of whoever was named before. A name the
    /// journal knows already keeps its spelling. Someone left at no visit at
    /// all is forgotten.
    @discardableResult
    public func setCompanions(_ names: [String], at id: Visit.ID, now: Date = .now) async throws -> Visit {
        let wanted = Companion.unique(names.compactMap(Companion.tidy))
        if let visit = try await visit(id), !visit.isDeleted, try await companions(at: id).map(\.key) == wanted.map(Companion.key) { return visit }
        // A visit somebody was named at is the user's, never the keeper's to take away.
        return try await change(id, now: now) { _, db in try Self.setCompanions(wanted, at: id, now: now, db) }
    }

    /// Another name for someone. Refused when somebody else has it: those two
    /// are made one with `mergeCompanion`.
    public func renameCompanion(_ id: Companion.ID, to typed: String) async throws {
        guard let name = Companion.tidy(typed) else { return }
        try await writer.write { db in
            guard var companion = try Companion.fetchOne(db, key: id) else { throw JournalError.companionNotFound }
            let key = Companion.key(of: name)
            guard try Companion.filter(Column("key") == key && Column("id") != id).isEmpty(db) else { throw JournalError.nameTaken }
            companion.name = name
            companion.key = key
            try companion.update(db)
        }
    }

    /// Two names for one person: every visit of the first becomes the other's.
    public func mergeCompanion(_ id: Companion.ID, into other: Companion.ID) async throws {
        guard id != other else { return }
        try await writer.write { db in
            guard let gone = try Companion.fetchOne(db, key: id), try Companion.exists(db, key: other) else { throw JournalError.companionNotFound }
            // At a visit both were named at, the other is there already.
            try db.execute(sql: "UPDATE OR IGNORE visitCompanion SET companionID = ? WHERE companionID = ?", arguments: [other, id])
            try gone.delete(db)
        }
    }

    /// Takes someone out of the journal. The visits stay.
    public func forgetCompanion(_ id: Companion.ID) async throws {
        _ = try await writer.write { db in try Companion.deleteOne(db, key: id) }
    }

    // MARK: - Shared pieces

    static func companions(at visitID: Visit.ID, _ db: Database) throws -> [Companion] {
        try Companion.fetchAll(db, sql: """
            SELECT c.* FROM companion c JOIN visitCompanion w ON w.companionID = c.id WHERE w.visitID = ? ORDER BY w.position, c.name
            """, arguments: [visitID])
    }

    static func setCompanions(_ names: [String], at visitID: Visit.ID, now: Date, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM visitCompanion WHERE visitID = ?", arguments: [visitID])
        for (position, name) in Companion.unique(names.compactMap(Companion.tidy)).enumerated() {
            var companion = Companion(name: name, createdAt: now)
            if let known = try Companion.filter(Column("key") == companion.key).fetchOne(db) { companion = known } else { try companion.insert(db) }
            try VisitCompanion(visitID: visitID, companionID: companion.id, position: position).insert(db)
        }
        try dropStrayCompanions(db)
    }

    /// After deletes that can't be undone any more: who was only there goes too.
    static func forgetCompanionsOfSweptVisits(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM visitCompanion WHERE visitID IN (SELECT id FROM visit WHERE sweptAt IS NOT NULL)")
        try dropStrayCompanions(db)
    }

    private static func dropStrayCompanions(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM companion WHERE id NOT IN (SELECT companionID FROM visitCompanion)")
    }
}
