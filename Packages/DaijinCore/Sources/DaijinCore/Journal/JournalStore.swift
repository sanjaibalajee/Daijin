import Foundation
import GRDB

/// One journal backed by one SQLite file: places, visits, the facts about each
/// photo, saved places, remembered shops and capture windows.
///
/// It never holds an amount. The ledger is another file, and no query crosses
/// from one to the other: what a visit cost is asked of the ledger by the
/// visit's identifier.
public final class JournalStore: Sendable {
    public let kind: LedgerKind
    let writer: any DatabaseWriter

    /// Opens or creates the journal at `url`. Refuses a file of another kind.
    public convenience init(url: URL, kind: LedgerKind, now: Date = .now) throws {
        try self.init(
            writer: DatabaseQueue(path: url.path(percentEncoded: false), configuration: Self.configuration),
            kind: kind,
            now: now
        )
    }

    /// A journal that lives in memory, for tests and previews.
    public static func inMemory(kind: LedgerKind = .personal, now: Date = .now) throws -> JournalStore {
        try JournalStore(writer: DatabaseQueue(configuration: configuration), kind: kind, now: now)
    }

    private init(writer: any DatabaseWriter, kind: LedgerKind, now: Date) throws {
        self.writer = writer
        self.kind = kind
        try JournalSchema.migrator.migrate(writer)
        try writer.write { db in
            if let info = try JournalInfo.fetchOne(db) {
                guard info.kind == kind else { throw JournalError.wrongJournalKind }
            } else {
                try JournalInfo(kind: kind, createdAt: now).insert(db)
            }
        }
    }

    /// As for the ledger: no statement arguments in errors, and deleted rows
    /// are overwritten.
    private static var configuration: Configuration {
        var configuration = Configuration()
        configuration.label = "Daijin.Journal"
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        return configuration
    }

    // MARK: - Places

    /// Adds a place, or changes the one with the same identifier. A starter
    /// place or an Apple place that is already here is returned as it is, under
    /// the name the user knows it by.
    @discardableResult
    public func upsertPlace(_ place: Place) async throws -> Place {
        try await writer.write { db in
            if try !Place.exists(db, key: place.id) {
                if let seedID = place.origin.seedID, let known = try Place.filter(Column("seedID") == seedID).fetchOne(db) { return known }
                if let appleID = place.appleID, let known = try Place.filter(Column("appleID") == appleID).fetchOne(db) { return known }
            }
            try place.save(db)
            return place
        }
    }

    public func place(_ id: Place.ID) async throws -> Place? {
        try await writer.read { db in try Place.fetchOne(db, key: id) }
    }

    public func places() async throws -> [Place] {
        try await writer.read { db in try Place.order(Column("name").collating(.localizedCaseInsensitiveCompare), Column("id")).fetchAll(db) }
    }

    // MARK: - Visits

    /// Adds a visit. Adding the same identifier again changes nothing and
    /// returns the visit that is there, so a step cut short can be repeated.
    ///
    /// - Parameters:
    ///   - audience: Left out, it follows the kind of place.
    ///   - window: The capture window this photo answers, marked as used in the
    ///     same step.
    @discardableResult
    public func addVisit(
        id: Visit.ID = .make(),
        at placeID: Place.ID?,
        startedAt: Date,
        note: String = "",
        origin: Visit.Origin,
        audience: Visit.Audience? = nil,
        moment: Moment? = nil,
        window: String? = nil,
        now: Date = .now
    ) async throws -> Visit {
        try await writer.write { db in
            if let existing = try Visit.fetchOne(db, key: id) { return existing }
            let place = try placeID.map { id in
                guard let place = try Place.fetchOne(db, key: id) else { throw JournalError.placeNotFound }
                return place
            }
            let visit = Visit(
                id: id, placeID: placeID, startedAt: startedAt, note: Self.tidy(note), origin: origin,
                audience: audience ?? Visit.defaultAudience(at: place?.category), isAudienceChosen: audience != nil,
                moment: moment, createdAt: now
            )
            try visit.insert(db)
            if let moment { try Self.keep(moment, db) }
            if let window {
                try db.execute(
                    sql: "UPDATE captureWindow SET visitID = ? WHERE sourceItemID = ? AND visitID IS NULL", arguments: [id, window]
                )
            }
            return visit
        }
    }

    /// A visit by its identifier, deleted or not.
    public func visit(_ id: Visit.ID) async throws -> Visit? {
        try await writer.read { db in try Visit.fetchOne(db, key: id) }
    }

    /// Every visit that wasn't deleted, newest first.
    public func visits() async throws -> [Visit] {
        try await writer.read { db in try Self.liveVisits(db) }
    }

    /// Attaches the photo, or replaces the one there. The files of a replaced
    /// photo are queued for sweeping.
    @discardableResult
    public func setMoment(_ moment: Moment, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await change(id, now: now) { visit, db in
            if let old = visit.moment { try Self.discard(old, keeping: moment, now: now, db) }
            visit.moment = moment
            try Self.keep(moment, db)
        }
    }

    /// What you had.
    @discardableResult
    public func setNote(_ note: String, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await change(id, now: now) { visit, _ in visit.note = Self.tidy(note) }
    }

    /// Says where a visit was, or changes it. Who sees the visit follows the
    /// new place unless the user chose that themselves.
    @discardableResult
    public func setPlace(_ placeID: Place.ID?, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await change(id, now: now) { visit, db in
            let place = try placeID.map { id in
                guard let place = try Place.fetchOne(db, key: id) else { throw JournalError.placeNotFound }
                return place
            }
            visit.placeID = placeID
            if !visit.isAudienceChosen { visit.audience = Visit.defaultAudience(at: place?.category) }
        }
    }

    @discardableResult
    public func setAudience(_ audience: Visit.Audience, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await change(id, now: now) { visit, _ in
            visit.audience = audience
            visit.isAudienceChosen = true
        }
    }

    /// One change to a visit that is still there.
    private func change(
        _ id: Visit.ID, now: Date, _ body: @escaping @Sendable (inout Visit, Database) throws -> Void
    ) async throws -> Visit {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: id), !visit.isDeleted else { throw JournalError.visitNotFound }
            try body(&visit, db)
            visit.updatedAt = now
            try visit.update(db)
            return visit
        }
    }

    private static func tidy(_ note: String) -> String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Delete

    /// Takes a visit out of every screen. Its row and files stay for now: the
    /// files are queued for `filesToSweep`, and `undo` brings the visit back.
    public func deleteVisit(_ id: Visit.ID, now: Date = .now) async throws -> JournalUndo {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: id), !visit.isDeleted else { throw JournalError.visitNotFound }
            visit.deletedAt = now
            visit.updatedAt = now
            try visit.update(db)
            if let moment = visit.moment { try Self.discard(moment, keeping: nil, now: now, db) }
            return JournalUndo(visitID: id, deletedAt: now)
        }
    }

    /// Brings a deleted visit back, with its photo if that wasn't swept yet.
    public func undo(_ undo: JournalUndo, now: Date = .now) async throws {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: undo.visitID), visit.deletedAt == undo.deletedAt else {
                throw JournalError.changedSinceUndo
            }
            visit.deletedAt = nil
            visit.updatedAt = now
            try visit.update(db)
            if let moment = visit.moment { try Self.keep(moment, db) }
        }
    }

    /// Photo files nothing shows any more, queued before `moment`. Giving undo
    /// its time is the caller's choice of `moment`.
    public func filesToSweep(discardedBefore moment: Date) async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM discardedFile WHERE discardedAt <= ? ORDER BY name", arguments: [moment])
        }
    }

    /// The caller removed these files. A deleted visit that is undone after
    /// this comes back without its photo.
    public func didSweep(_ names: [String]) async throws {
        try await writer.write { db in
            try DiscardedFile.filter(names.contains(Column("name"))).deleteAll(db)
            for var visit in try Visit.filter(Column("deletedAt") != nil && names.contains(Column("fileName"))).fetchAll(db) {
                visit.moment = nil
                try visit.update(db)
            }
        }
    }

    /// A demo photo is part of the app, so it is never swept.
    private static func discard(_ moment: Moment, keeping kept: Moment?, now: Date, _ db: Database) throws {
        guard !moment.isSample else { return }
        for name in Set([moment.fileName, moment.thumbName]).subtracting([kept?.fileName, kept?.thumbName].compactMap { $0 }) {
            try DiscardedFile(name: name, discardedAt: now).save(db)
        }
    }

    private static func keep(_ moment: Moment, _ db: Database) throws {
        try DiscardedFile.filter([moment.fileName, moment.thumbName].contains(Column("name"))).deleteAll(db)
    }

    // MARK: - Saved places

    /// Puts a place on the "want to go" list.
    public func savePlace(_ id: Place.ID, now: Date = .now) async throws {
        try await writer.write { db in
            guard try Place.exists(db, key: id) else { throw JournalError.placeNotFound }
            guard try !SavedPlace.exists(db, key: id) else { return }
            try SavedPlace(placeID: id, savedAt: now).insert(db)
        }
    }

    public func unsavePlace(_ id: Place.ID) async throws {
        _ = try await writer.write { db in try SavedPlace.deleteOne(db, key: id) }
    }

    /// Saved last, shown first.
    public func savedPlaces() async throws -> [Place] {
        try await writer.read { db in
            try Place.fetchAll(db, sql: """
                SELECT p.* FROM place p JOIN savedPlace s ON s.placeID = p.id ORDER BY s.savedAt DESC, p.id
                """)
        }
    }

    // MARK: - Remembered shops

    /// Keeps the user's answer to "which place is this shop?", by
    /// `MerchantIdentity.key`. A later answer replaces an earlier one.
    public func rememberShop(_ merchantKey: String, at placeID: Place.ID, now: Date = .now) async throws {
        guard !merchantKey.isEmpty else { return }
        try await writer.write { db in
            guard try Place.exists(db, key: placeID) else { throw JournalError.placeNotFound }
            try ShopPlace(merchantKey: merchantKey, placeID: placeID, answeredAt: now).save(db)
        }
    }

    public func forgetShop(_ merchantKey: String) async throws {
        _ = try await writer.write { db in try ShopPlace.deleteOne(db, key: merchantKey) }
    }

    public func rememberedShops() async throws -> [String: Place.ID] {
        try await writer.read { db in
            Dictionary(uniqueKeysWithValues: try ShopPlace.fetchAll(db).map { ($0.merchantKey, $0.placeID) })
        }
    }

    // MARK: - Capture windows

    /// Two reports this close together are one payment: the tap and the bank's
    /// message about it.
    static let samePayment: TimeInterval = 3 * 60

    /// Opens the window for a payment and returns the one that is open for it.
    /// The same item again changes nothing. A second report of the same payment
    /// joins the window the first one opened, and adds what only it knows.
    @discardableResult
    public func openWindow(_ window: CaptureWindow) async throws -> CaptureWindow {
        try await writer.write { db in
            if let known = try CaptureWindow.fetchOne(db, key: window.sourceItemID) { return known }
            let twin = try CaptureWindow
                .filter(Column("visitID") == nil && Column("closedAt") == nil)
                .filter((window.openedAt - Self.samePayment...window.openedAt + Self.samePayment).contains(Column("openedAt")))
                .order(Column("openedAt"), Column("sourceItemID"))
                .fetchOne(db)
            guard var twin else {
                try window.insert(db)
                return window
            }
            if twin.coordinate == nil {
                twin.coordinate = window.coordinate
                twin.accuracy = window.accuracy
            }
            twin.merchantKey = twin.merchantKey ?? window.merchantKey
            try twin.update(db)
            return twin
        }
    }

    /// The user doesn't want to take this photo.
    public func closeWindow(_ sourceItemID: String, now: Date = .now) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE captureWindow SET closedAt = ? WHERE sourceItemID = ? AND closedAt IS NULL", arguments: [now, sourceItemID]
            )
        }
    }

    public func window(_ sourceItemID: String) async throws -> CaptureWindow? {
        try await writer.read { db in try CaptureWindow.fetchOne(db, key: sourceItemID) }
    }

    /// Windows still waiting for their photo, newest first.
    public func openWindows(at moment: Date) async throws -> [CaptureWindow] {
        try await writer.read { db in
            try CaptureWindow
                .filter(Column("visitID") == nil && Column("closedAt") == nil && Column("openedAt") > moment - CaptureWindow.length)
                .order(Column("openedAt").desc, Column("sourceItemID"))
                .fetchAll(db)
        }
    }

    /// Used windows whose visit the ledger hasn't been told about yet.
    func windowsAwaitingLink() async throws -> [CaptureWindow] {
        try await writer.read { db in
            try CaptureWindow
                .filter(Column("visitID") != nil && Column("linkedAt") == nil)
                .order(Column("openedAt"), Column("sourceItemID"))
                .fetchAll(db)
        }
    }

    func markWindowLinked(_ sourceItemID: String, now: Date) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE captureWindow SET linkedAt = ? WHERE sourceItemID = ? AND linkedAt IS NULL", arguments: [now, sourceItemID]
            )
        }
    }

    /// Forgets windows opened before `moment`. Their visits stay.
    public func pruneWindows(openedBefore moment: Date) async throws {
        _ = try await writer.write { db in try CaptureWindow.filter(Column("openedAt") < moment).deleteAll(db) }
    }

    // MARK: - Erase

    /// Removes every record from this journal only. Photo files are the
    /// caller's to remove.
    public func eraseAllRecords() async throws {
        try await writer.write { db in try JournalSchema.deleteAllRecords(db) }
        // As for the ledger: shrinking the file is housekeeping.
        try? await writer.vacuum()
    }

    /// Everything stored, for comparing two journals.
    func contents() async throws -> JournalContents {
        try await writer.read { db in
            JournalContents(
                places: try Place.order(Column("id")).fetchAll(db),
                visits: try Visit.order(Column("id")).fetchAll(db),
                saved: try SavedPlace.order(Column("placeID")).fetchAll(db),
                shops: try ShopPlace.order(Column("merchantKey")).fetchAll(db),
                windows: try CaptureWindow.order(Column("sourceItemID")).fetchAll(db),
                discarded: try DiscardedFile.order(Column("name")).fetchAll(db)
            )
        }
    }
}

/// Reverses one delete. Kept in memory only, as `LedgerUndo` is.
public struct JournalUndo: Sendable {
    public let visitID: Visit.ID
    let deletedAt: Date
}

struct JournalContents: Equatable, Sendable {
    var places: [Place]
    var visits: [Visit]
    var saved: [SavedPlace]
    var shops: [ShopPlace]
    var windows: [CaptureWindow]
    var discarded: [DiscardedFile]

    var isEmpty: Bool { places.isEmpty && visits.isEmpty && saved.isEmpty && shops.isEmpty && windows.isEmpty && discarded.isEmpty }
}
