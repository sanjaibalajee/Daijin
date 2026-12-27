import Foundation
import GRDB

// A deleted visit can be brought back for thirty days: the caller sweeps with
// `filesToSweep(discardedBefore: now - keptAfterDelete)`. A sweep, or
// `deleteForGood`, ends that.
extension JournalStore {
    public static let keptAfterDelete: TimeInterval = 30 * 86_400

    /// Visits that were deleted and can still be brought back, the last deleted first.
    public func recentlyDeletedVisits(now: Date = .now) async throws -> [JournalRow] {
        let oldest = now - Self.keptAfterDelete
        return try await writer.read { db in
            let visits = try Visit
                .filter(Column("deletedAt") != nil && Column("sweptAt") == nil && Column("deletedAt") > oldest)
                .order(Column("deletedAt").desc, Column("startedAt").desc, Column("id")).fetchAll(db)
            let places = Dictionary(uniqueKeysWithValues: try Place.fetchAll(db).map { ($0.id, $0) })
            return visits.map { JournalRow(visit: $0, place: $0.placeID.flatMap { places[$0] }) }
        }
    }

    /// Brings back a visit from `recentlyDeletedVisits` with its photo. Friends
    /// lost it when it was deleted, so it is "Only me" until the user shares it again.
    @discardableResult
    public func restoreDeletedVisit(_ id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await writer.write { db in
            guard let deletedAt = try Visit.fetchOne(db, key: id)?.deletedAt else { throw JournalError.visitNotFound }
            var visit = try Self.bringBack(id, deletedAt: deletedAt, now: now, db)
            guard visit.moment != nil else { return visit }
            visit.audience = .onlyMe
            visit.isAudienceChosen = true
            visit.audienceChosenAt = nil
            try visit.update(db)
            return visit
        }
    }

    /// Ends the thirty days of these visits now. As with `filesToSweep`, the
    /// files named are the caller's to remove, and `didSweep` follows.
    public func deleteForGood(_ ids: [Visit.ID], now: Date = .now) async throws -> [String] {
        try await writer.write { db in
            let queued = Set(try String.fetchAll(db, sql: "SELECT name FROM discardedFile"))
            var names: Set<String> = []
            for var visit in try Visit.filter(ids.contains(Column("id")) && Column("deletedAt") != nil && Column("sweptAt") == nil).fetchAll(db) {
                let own = queued.intersection([visit.moment?.fileName, visit.moment?.thumbName].compactMap(\.self))
                names.formUnion(own)
                visit.moment = nil
                try visit.update(db)
                try db.execute(sql: "UPDATE visit SET sweptAt = ? WHERE id = ?", arguments: [now, visit.id])
                for name in own {
                    try db.execute(sql: "UPDATE discardedFile SET handedAt = COALESCE(handedAt, ?) WHERE name = ?", arguments: [now, name])
                }
            }
            try Self.forgetCompanionsOfSweptVisits(db)
            return names.sorted()
        }
    }

    /// Every photo file a row still speaks of: those of visits, of deleted ones
    /// that can come back, and those queued for removal. Any other is a stray.
    public func namedFiles() async throws -> Set<String> {
        try await writer.read { db in
            Set(try String.fetchAll(db, sql: """
                SELECT fileName FROM visit WHERE fileName IS NOT NULL UNION SELECT thumbName FROM visit WHERE thumbName IS NOT NULL
                UNION SELECT name FROM discardedFile
                """))
        }
    }
}
