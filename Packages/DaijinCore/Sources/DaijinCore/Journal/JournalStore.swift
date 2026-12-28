import Foundation
import GRDB
import Synchronization

/// One journal backed by one SQLite file: places, visits, the facts about each
/// photo, saved places, remembered shops and capture windows.
///
/// It never holds an amount. The ledger is another file, and no query crosses
/// from one to the other: what a visit cost is asked of the ledger by the
/// visit's identifier.
public final class JournalStore: Sendable {
    public let kind: LedgerKind
    let writer: any DatabaseWriter
    /// Who sees a new photo, by kind of place.
    private let audiences = Mutex(AudienceDefaults())
    public var audienceDefaults: AudienceDefaults {
        get { audiences.withLock(\.self) }
        set { audiences.withLock { $0 = newValue } }
    }

    /// Whose clock a new visit is written down by. `JournalVault` sets the
    /// iPhone's. Left out, visits are read by the calendar they are shown with.
    private let zone = Mutex<(@Sendable () -> TimeZone)?>(nil)
    var currentZone: (@Sendable () -> TimeZone)? {
        get { zone.withLock { $0 } }
        set { zone.withLock { $0 = newValue } }
    }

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
        try await writer.write { db in try Self.take(place, db) }
    }

    /// `upsertPlace` inside a write that does more.
    static func take(_ place: Place, _ db: Database) throws -> Place {
        guard let known = try Place.fetchOne(db, key: place.id) else {
            if let seedID = place.origin.seedID, let known = try Place.filter(Column("seedID") == seedID).fetchOne(db) { return known }
            if let appleID = place.appleID, let known = try Place.filter(Column("appleID") == appleID).fetchOne(db) { return known }
            try place.insert(db)
            return place
        }
        var changed = place
        // A starter place comes from the catalogue, which doesn't know that it shut.
        changed.closedAt = known.closedAt
        try changed.update(db)
        return changed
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
    ///   - names: Who was there.
    ///   - utcOffset: Of the clock there. Left out, it is the iPhone's.
    ///   - placing: How `JournalKeeper` found the place of a payment.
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
        with names: [String] = [],
        utcOffset: Int? = nil,
        placing: Visit.Placing? = nil,
        now: Date = .now
    ) async throws -> Visit {
        let defaults = audienceDefaults, offset = utcOffset ?? currentZone?().secondsFromGMT(for: startedAt)
        return try await writer.write { db in
            if let existing = try Visit.fetchOne(db, key: id) { return existing }
            let place = try placeID.map { id in
                guard let place = try Place.fetchOne(db, key: id) else { throw JournalError.placeNotFound }
                return place
            }
            var visit = Visit(
                id: id, placeID: placeID, startedAt: startedAt, note: Self.tidy(note), origin: origin,
                audience: audience ?? Visit.defaultAudience(at: place?.category), isAudienceChosen: audience != nil,
                moment: moment, createdAt: now, utcOffset: offset
            )
            visit.placing = placing
            if audience != nil { visit.audienceChosenAt = now }
            defaults.settle(&visit, at: place?.category)
            try visit.insert(db)
            if let moment { try Self.keep(moment, db) }
            if !names.isEmpty { try Self.setCompanions(names, at: id, now: now, db) }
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

    /// Every visit, deleted ones too, for `JournalKeeper`.
    func allVisits() async throws -> [Visit] {
        try await writer.read { db in try Visit.order(Column("id")).fetchAll(db) }
    }

    /// Says whose the visit's payment is to decide. Not a change the user made,
    /// so `updatedAt` stays.
    func setPairing(_ pairing: Visit.Pairing?, for id: Visit.ID) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE visit SET pairing = ? WHERE id = ? AND deletedAt IS NULL", arguments: [pairing?.rawValue, id])
        }
    }

    /// The keeper is surer, or less sure, of a visit's place than it was. Not a
    /// change the user made either.
    func setPlacing(_ placing: Visit.Placing, for id: Visit.ID) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE visit SET placing = ? WHERE id = ? AND deletedAt IS NULL", arguments: [placing.rawValue, id])
        }
    }

    /// Takes away a row that stood for a payment and had no photo: for
    /// `JournalKeeper`, when the payment has another visit or is no visit after
    /// all. Nothing is left behind, so the payment can be taken in again.
    @discardableResult
    func removeBareVisit(_ id: Visit.ID) async throws -> Bool {
        try await writer.write { db in
            try db.execute(
                sql: "DELETE FROM visit WHERE id = ? AND origin = 'payment' AND fileName IS NULL AND deletedAt IS NULL", arguments: [id]
            )
            return db.changesCount > 0
        }
    }

    /// Attaches the photo, or replaces the one there. The files of a replaced
    /// photo are queued for sweeping.
    @discardableResult
    public func setMoment(_ moment: Moment, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        let defaults = audienceDefaults
        return try await change(id, now: now) { visit, db in
            let isFirst = visit.moment == nil
            if let old = visit.moment { try Self.discard(old, keeping: moment, now: now, db) }
            visit.moment = moment
            if isFirst {
                defaults.settle(&visit, at: try visit.placeID.flatMap { try Place.fetchOne(db, key: $0) }?.category)
            }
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
        let defaults = audienceDefaults
        return try await change(id, now: now) { visit, db in
            let place = try placeID.map { id in
                guard let place = try Place.fetchOne(db, key: id) else { throw JournalError.placeNotFound }
                return place
            }
            let old = try visit.placeID.flatMap { try Place.fetchOne(db, key: $0) }
            visit.placeID = placeID
            if visit.isAdopted { visit.placing = .sure }
            defaults.settle(&visit, at: place?.category, before: .some(old?.category))
        }
    }

    @discardableResult
    public func setAudience(_ audience: Visit.Audience, for id: Visit.ID, now: Date = .now) async throws -> Visit {
        try await setAudience(audience, chosenAt: now, for: id, now: now)
    }

    /// - Parameter date: When the user chose it, for a choice carried over from
    ///   another visit. `nil` where it was a default's.
    @discardableResult
    func setAudience(_ audience: Visit.Audience, chosenAt date: Date?, for id: Visit.ID, now: Date) async throws -> Visit {
        try await change(id, now: now) { visit, _ in
            visit.audience = audience
            visit.isAudienceChosen = true
            visit.audienceChosenAt = date
        }
    }

    /// One change to a visit that is still there.
    func change(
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

    // Rows and files are changed in this order, so that no visit on screen ever
    // points at a file that is gone:
    //
    // - Deleting: `deleteVisit` first. The files stay on disk, queued. Later,
    //   `filesToSweep` hands their names out and in the same write ends every
    //   undo of a delete that old. Only then are the files removed, and
    //   `didSweep` says so. Stopped anywhere, the next sweep names them again.
    // - Clearing the sample or erasing: `eraseAllRecords` returns the names of
    //   the files its rows referred to as it removes the rows. The files are
    //   removed after that, never before.
    // - Adding: the files are written before `addVisit` or `setMoment` names them.

    /// Takes a visit out of every screen. Its row and files stay for now: the
    /// files are queued for `filesToSweep`, and `undo` brings the visit back
    /// until a sweep passes it.
    public func deleteVisit(_ id: Visit.ID, now: Date = .now) async throws -> JournalUndo {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: id), !visit.isDeleted else { throw JournalError.visitNotFound }
            visit.deletedAt = now
            visit.updatedAt = now
            try visit.update(db)
            if let moment = visit.moment { try Self.discard(moment, keeping: nil, now: now, db) }
            // The file keeps milliseconds. `undo` compares with what is stored,
            // not with the clock's finer reading.
            guard let stored = try Visit.fetchOne(db, key: id)?.deletedAt else { throw JournalError.visitNotFound }
            return JournalUndo(visitID: id, step: .deleted(at: stored))
        }
    }

    /// Takes one step back: a deleted visit returns with its photo, a removed
    /// photo to its visit, and a visit added by hand goes again. Refused once
    /// `filesToSweep` has handed the files out, and when the visit changed since
    /// in a way that would be lost.
    public func undo(_ undo: JournalUndo, now: Date = .now) async throws {
        switch undo.step {
        case .deleted(let date): _ = try await writer.write { db in try Self.bringBack(undo.visitID, deletedAt: date, now: now, db) }
        case .photoRemoved(let moment): try await putBack(moment, on: undo.visitID, now: now)
        case .added: try await takeBackAdded(undo.visitID)
        }
    }

    @discardableResult
    static func bringBack(_ id: Visit.ID, deletedAt: Date, now: Date, _ db: Database) throws -> Visit {
        guard var visit = try Visit.fetchOne(db, key: id), visit.deletedAt == deletedAt,
              try Bool.fetchOne(db, sql: "SELECT sweptAt IS NULL FROM visit WHERE id = ?", arguments: [id]) == true
        else { throw JournalError.changedSinceUndo }
        visit.deletedAt = nil
        visit.updatedAt = now
        try visit.update(db)
        if let moment = visit.moment { try keep(moment, db) }
        return visit
    }

    /// Hands out the photo files nothing shows any more, queued up to `moment`,
    /// for the caller to remove from disk. Giving undo its time is the caller's
    /// choice of `moment`.
    ///
    /// In the same write, every delete made up to `moment` becomes final: its
    /// `JournalUndo` is refused from now on and the deleted row lets go of the
    /// files. So a file named here can never be shown again. Remove the files
    /// after this returns and then call `didSweep`; until then the same names
    /// are handed out again.
    public func filesToSweep(discardedBefore moment: Date) async throws -> [String] {
        try await writer.write { db in
            let names = try String.fetchAll(db, sql: "SELECT name FROM discardedFile WHERE discardedAt <= ? ORDER BY name", arguments: [moment])
            let passed = try Visit.filter(Column("deletedAt") != nil && Column("deletedAt") <= moment && Column("sweptAt") == nil).fetchAll(db)
            for var visit in passed {
                if let photo = visit.moment, names.contains(photo.fileName) || names.contains(photo.thumbName) {
                    visit.moment = nil
                    try visit.update(db)
                }
                try db.execute(sql: "UPDATE visit SET sweptAt = ? WHERE id = ?", arguments: [moment, visit.id])
            }
            if !passed.isEmpty { try Self.forgetCompanionsOfSweptVisits(db) }
            // A photo taken off a visit can't be put back from here on either.
            try db.execute(sql: "UPDATE discardedFile SET handedAt = ? WHERE discardedAt <= ? AND handedAt IS NULL", arguments: [moment, moment])
            return names
        }
    }

    /// The caller removed these files from disk.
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
    static func discard(_ moment: Moment, keeping kept: Moment?, now: Date, _ db: Database) throws {
        guard !moment.isSample else { return }
        for name in Set([moment.fileName, moment.thumbName]).subtracting([kept?.fileName, kept?.thumbName].compactMap { $0 }) {
            try DiscardedFile(name: name, discardedAt: now).save(db)
        }
    }

    static func keep(_ moment: Moment, _ db: Database) throws {
        try DiscardedFile.filter([moment.fileName, moment.thumbName].contains(Column("name"))).deleteAll(db)
    }

    // MARK: - Saved places

    /// Puts a place on the "want to go" list, again if the user has been since.
    public func savePlace(_ id: Place.ID, now: Date = .now) async throws {
        try await writer.write { db in
            guard try Place.exists(db, key: id) else { throw JournalError.placeNotFound }
            guard try !Self.wishes(db).contains(where: { $0.placeID == id }) else { return }
            try SavedPlace(placeID: id, savedAt: now).save(db)
        }
    }

    public func unsavePlace(_ id: Place.ID) async throws {
        _ = try await writer.write { db in try SavedPlace.deleteOne(db, key: id) }
    }

    /// Saved last, shown first. One that has shut is nowhere to go, and is back
    /// here if it opens again.
    public func savedPlaces() async throws -> [Place] {
        try await wantedPlaces().map(\.place)
    }

    /// What is still wished for, saved first. A visit after it was saved
    /// ends a wish, and with that visit deleted it stands again.
    static func wishes(_ db: Database) throws -> [SavedPlace] {
        try SavedPlace.fetchAll(db, sql: """
            SELECT s.* FROM savedPlace s WHERE NOT EXISTS (
                SELECT 1 FROM visit v WHERE v.placeID = s.placeID AND v.deletedAt IS NULL AND v.startedAt > s.savedAt
            ) ORDER BY s.savedAt, s.placeID
            """)
    }

    // MARK: - Remembered shops

    /// Keeps the user's answer to "which place is this shop?", by
    /// `MerchantIdentity.key`. A shop with branches keeps one answer for each
    /// place given; `PlaceMatcher` and `JournalKeeper` use an answer only where
    /// it can mean one place. Returns `false` and keeps nothing for a payment
    /// gateway or an empty key, which stand for many shops.
    @discardableResult
    public func rememberShop(_ merchantKey: String, at placeID: Place.ID, now: Date = .now) async throws -> Bool {
        guard MerchantIdentity(name: merchantKey).canBeRemembered else { return false }
        return try await writer.write { db in
            guard try Place.exists(db, key: placeID) else { throw JournalError.placeNotFound }
            try ShopPlace(merchantKey: merchantKey, placeID: placeID, answeredAt: now).save(db)
            return true
        }
    }

    /// Takes back an answer: the one about `placeID`, or every answer for the
    /// shop. For a correction, forget the wrong place and remember the right one.
    public func forgetShop(_ merchantKey: String, at placeID: Place.ID? = nil) async throws {
        _ = try await writer.write { db in
            var answers = ShopPlace.filter(Column("merchantKey") == merchantKey)
            if let placeID { answers = answers.filter(Column("placeID") == placeID) }
            return try answers.deleteAll(db)
        }
    }

    public func rememberedShops() async throws -> RememberedShops {
        try await writer.read { db in
            let answers = try ShopPlace.order(Column("answeredAt"), Column("placeID")).fetchAll(db)
            return RememberedShops(Dictionary(grouping: answers, by: \.merchantKey).mapValues { $0.map(\.placeID) })
        }
    }

    // MARK: - Capture windows

    /// Opens the window for a payment, and says whether to ask for the photo.
    ///
    /// One payment is asked about once. The same item again, and a second
    /// report of the same payment (within a few minutes, naming the same shop
    /// or no shop) share the window the first one opened and never prompt,
    /// whether that window is still open, was used or was sent away. Two
    /// reports that name different shops are two payments with a window each.
    ///
    /// A later report adds where the tap was if the window doesn't know. It
    /// never changes the window's shop: that a message came a minute after a
    /// tap doesn't make it about the same shop.
    ///
    /// - Parameter now: A report that arrives after its half hour opens no prompt.
    @discardableResult
    public func openWindow(_ window: CaptureWindow, now: Date = .now) async throws -> WindowOpening {
        try await writer.write { db in
            if let known = try CaptureWindow.fetchOne(db, key: window.sourceItemID) {
                return WindowOpening(window: known, shouldPrompt: false)
            }
            let around = window.openedAt - CaptureWindow.samePayment...window.openedAt + CaptureWindow.samePayment
            let twin = try CaptureWindow.filter(around.contains(Column("openedAt"))).fetchAll(db)
                .filter { $0.isSamePayment(as: window) }
                .min {
                    (abs($0.openedAt.timeIntervalSince(window.openedAt)), $0.sourceItemID) < (abs($1.openedAt.timeIntervalSince(window.openedAt)), $1.sourceItemID)
                }
            guard var twin else {
                try window.insert(db)
                return WindowOpening(window: window, shouldPrompt: window.isOpen(at: now))
            }
            if twin.coordinate == nil, window.coordinate != nil {
                twin.coordinate = window.coordinate
                twin.accuracy = window.accuracy
                try twin.update(db)
            }
            return WindowOpening(window: twin, shouldPrompt: false)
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

    /// Windows that know where their tap was.
    func windowsWithFix() async throws -> [CaptureWindow] {
        try await writer.read { db in
            try CaptureWindow.filter(Column("latitude") != nil && Column("longitude") != nil).order(Column("openedAt"), Column("sourceItemID")).fetchAll(db)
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

    /// Takes the tap's position off windows opened before `moment`. By then
    /// it has helped to find the place, or never will.
    public func forgetTapSpots(openedBefore moment: Date) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE captureWindow SET latitude = NULL, longitude = NULL, accuracy = NULL WHERE openedAt < ?", arguments: [moment])
        }
    }

    // MARK: - Erase

    /// Removes every record from this journal only, and returns the names of
    /// the photo files those records referred to: kept, replaced and deleted
    /// ones alike, never a sample picture. The files are the caller's to remove,
    /// and only after this returns, so nothing on screen loses its picture if
    /// the erase fails.
    @discardableResult
    public func eraseAllRecords() async throws -> [String] {
        let names = try await writer.write { db in
            let kept = try Row.fetchAll(db, sql: "SELECT fileName, thumbName FROM visit WHERE fileName IS NOT NULL").flatMap { row in
                [row["fileName"] as String?, row["thumbName"] as String?].compactMap { $0 }
            }
            let queued = try String.fetchAll(db, sql: "SELECT name FROM discardedFile")
            try JournalSchema.deleteAllRecords(db)
            return Set(kept + queued).filter { !$0.hasPrefix(Moment.samplePrefix) }.sorted()
        }
        // As for the ledger: shrinking the file is housekeeping.
        try? await writer.vacuum()
        return names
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
                discarded: try DiscardedFile.order(Column("name")).fetchAll(db),
                ruledOut: try RuledOutPlace.order(Column("sourceItemID"), Column("placeID")).fetchAll(db),
                quiet: try QuietShop.order(Column("merchantKey")).fetchAll(db),
                companions: try Companion.order(Column("key")).fetchAll(db),
                company: try VisitCompanion.order(Column("visitID"), Column("position")).fetchAll(db),
                looks: try TripLookRow.order(Column("tripID")).fetchAll(db)
            )
        }
    }
}

/// Reverses one step. Kept in memory only, as `LedgerUndo` is, and good until
/// `JournalStore.filesToSweep` passes the files of what it reverses.
public struct JournalUndo: Sendable {
    enum Step: Sendable {
        /// When, as the journal stored it.
        case deleted(at: Date)
        case photoRemoved(Moment)
        /// Added by hand.
        case added
    }

    public let visitID: Visit.ID
    let step: Step

    /// It takes a visit away again instead of bringing something back, so its
    /// payment may be a visit by itself after it.
    public var removesVisit: Bool { if case .added = step { true } else { false } }
}

struct JournalContents: Equatable, Sendable {
    var places: [Place]
    var visits: [Visit]
    var saved: [SavedPlace]
    var shops: [ShopPlace]
    var windows: [CaptureWindow]
    var discarded: [DiscardedFile]
    var ruledOut: [RuledOutPlace]
    var quiet: [QuietShop]
    var companions: [Companion]
    var company: [VisitCompanion]
    var looks: [TripLookRow]

    var isEmpty: Bool {
        places.isEmpty && visits.isEmpty && saved.isEmpty && shops.isEmpty && windows.isEmpty && discarded.isEmpty && ruledOut.isEmpty && quiet.isEmpty && companions.isEmpty && looks.isEmpty
    }
}
