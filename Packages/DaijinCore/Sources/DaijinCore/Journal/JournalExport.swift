import Foundation
import GRDB

/// A complete, readable copy of one journal: every visit that wasn't deleted,
/// the places, and the user's own answers about them. Like the journal it holds
/// no amount; `LedgerExport.visitLinks` says which entry paid for which visit.
/// The photos are files, named here and copied by the caller.
public struct JournalExport: Codable, Equatable, Sendable {
    /// A place the user wants to go to.
    public struct WantToGo: Codable, Equatable, Sendable {
        public var placeID: Place.ID
        public var savedAt: Date
    }

    /// The user's answer to "which place is this shop?".
    public struct ShopAnswer: Codable, Equatable, Sendable {
        public var merchantKey: String
        public var placeID: Place.ID
        public var answeredAt: Date
    }

    /// Someone the user named, and the visits they were at.
    public struct Company: Codable, Equatable, Sendable {
        public var name: String
        public var visitIDs: [Visit.ID]
    }

    /// A trip the user gave a name or a cover, by its first visit.
    public struct TripNote: Codable, Equatable, Sendable {
        public var firstVisitID: Visit.ID
        public var startedAt: Date
        public var name: String?
        public var coverVisitID: Visit.ID?
    }

    public var formatVersion = 1
    public var journal: LedgerKind
    public var exportedAt: Date
    public var places: [Place]
    public var visits: [Visit]
    public var wantToGo: [WantToGo]
    public var shopAnswers: [ShopAnswer]
    public var companions: [Company]
    public var trips: [TripNote]

    /// The photo of every visit that has one, without the thumbnails.
    public var photoNames: [String] { visits.compactMap(\.moment?.fileName) }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

extension JournalStore {
    public func export(now: Date = .now) async throws -> JournalExport {
        try await writer.read { db in
            JournalExport(
                journal: self.kind,
                exportedAt: now,
                places: try Place.order(Column("name"), Column("id")).fetchAll(db),
                visits: try Visit.filter(Column("deletedAt") == nil).order(Column("startedAt"), Column("id")).fetchAll(db),
                wantToGo: try SavedPlace.order(Column("savedAt"), Column("placeID")).fetchAll(db)
                    .map { .init(placeID: $0.placeID, savedAt: $0.savedAt) },
                shopAnswers: try ShopPlace.order(Column("merchantKey"), Column("placeID")).fetchAll(db)
                    .map { .init(merchantKey: $0.merchantKey, placeID: $0.placeID, answeredAt: $0.answeredAt) },
                companions: try Companion.order(Column("name"), Column("id")).fetchAll(db).compactMap { companion in
                    let ids = try Visit.ID.fetchAll(db, sql: """
                        SELECT v.id FROM visit v JOIN visitCompanion w ON w.visitID = v.id
                        WHERE w.companionID = ? AND v.deletedAt IS NULL ORDER BY v.startedAt, v.id
                        """, arguments: [companion.id])
                    return ids.isEmpty ? nil : .init(name: companion.name, visitIDs: ids)
                },
                // That one was looked at says nothing worth keeping.
                trips: try TripLookRow.filter(Column("name") != nil || Column("coverID") != nil).order(Column("startedAt"), Column("tripID")).fetchAll(db)
                    .map { .init(firstVisitID: $0.tripID, startedAt: $0.startedAt, name: $0.name, coverVisitID: $0.coverID) }
            )
        }
    }
}
