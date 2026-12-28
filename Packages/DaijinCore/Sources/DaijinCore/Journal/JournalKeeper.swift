import Foundation
import GRDB

/// Keeps the journal and the ledger in step.
///
/// They are two files with no transaction across them, so every function here
/// is made of steps that are each safe to repeat: stopped anywhere and run
/// again, it ends in the same place. Nothing here reads or writes an amount.
///
/// What ties a visit to a payment is one of two kinds. Evidence stays until the
/// user changes it: the tap a photo was taken after, or the user's own word.
/// Everything else is worked out, and worked out again from nothing on every
/// run: a photo joined to a bill by the shop or the clock, and a payment taken
/// in as a visit by itself. So the result depends on what is known, not on the
/// order it arrived in, and a tie that no longer holds is taken back. Where the
/// keeper can't be sure it ties nothing: an amount or a pin that is missing can
/// be added by the user, a wrong one is believed.
public enum JournalKeeper {
    /// What one run did, by visit.
    public struct Changes: Hashable, Sendable {
        /// Photos taken in a capture window, tied to the payment that opened it.
        public var linked: [Visit.ID] = []
        /// Rows made from a payment alone, taken away because another visit
        /// stands for that payment. What was written on them was kept.
        public var folded: [Visit.ID] = []
        /// Photos joined by the payment that followed.
        public var joined: [Visit.ID] = []
        /// Payments at a known place, taken in as visits.
        public var adopted: [Visit.ID] = []
        /// Visits whose payment was declined, moved to the retry that worked.
        public var moved: [Visit.ID] = []
        /// Visits made from a payment alone, taken away because the payment is
        /// no visit after all: deleted, declined, a delivery, a transfer, or at
        /// a shop that no longer means one place.
        public var removed: [Visit.ID] = []
        /// Visits that are still there and lost their payment: a join that no
        /// longer holds, or a payment another visit stands for.
        public var unlinked: [Visit.ID] = []

        public var isEmpty: Bool {
            linked.isEmpty && folded.isEmpty && joined.isEmpty && adopted.isEmpty && moved.isEmpty && removed.isEmpty && unlinked.isEmpty
        }
    }

    /// A restaurant's bill follows the photo within this.
    public static let joinWindow: TimeInterval = 3 * 3600
    /// A payment known only by its day may belong to any hour of it.
    static let sameDay: TimeInterval = 12 * 3600
    /// How long a photo taken in a capture window waits for the tap behind it
    /// to reach the ledger, before the shop or the clock may pair it instead.
    static let tapPatience: TimeInterval = 86_400
    /// A card that is declined is tried again, or another one is, within this.
    static let retryWindow: TimeInterval = 10 * 60
    /// A join older than this is left as it is. Statements come monthly, and
    /// what they add shouldn't take an amount off a photo from last season.
    static let settledAfter: TimeInterval = 45 * 86_400
    /// A bank writes down India's time, wherever the iPhone is.
    private static let bankClock = 19_800

    /// Everything, in the order that lets each step see the one before. One
    /// call reaches the end: a second one right after changes nothing.
    ///
    /// - Parameter homes: The towns the user named as home, or picked at the
    ///   first launch. See `Whereabouts`.
    @discardableResult
    public static func run(
        journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, homes: [Town] = [], now: Date = .now
    ) async throws -> Changes {
        try check(journal, ledger)
        var changes = Changes()
        try await keepVisitsOfLostLedger(journal: journal, ledger: ledger, now: now)
        changes.linked = try await linkCaptures(journal: journal, ledger: ledger, now: now)
        // From here on what was read is handed from step to step.
        var reading = Reading(journal: journal, ledger: ledger, now: now)
        try await clearDeadLinks(&reading)
        changes.moved = try await moveDeclined(&reading)
        // Evidence is settled before anything is worked out from it: a photo
        // that loses its payment here is one the joins below may still pair.
        let settled = try await foldDoubles(&reading, evidenceOnly: true)
        let joins = try await joinPayments(&reading, catalogue: catalogue)
        // A payment that was a row by itself and has just been joined to its photo.
        let folds = try await foldDoubles(&reading)
        let adoptions = try await adoptPayments(&reading, catalogue: catalogue, homes: homes)
        changes.joined = joins.joined
        changes.folded = settled.folded + folds.folded
        changes.adopted = adoptions.adopted
        changes.removed = adoptions.removed
        changes.unlinked = settled.unlinked + joins.unlinked + folds.unlinked + adoptions.unlinked
        return changes
    }

    /// Where both stores stood at some moment. While it stays the same there is
    /// nothing for a run to do.
    public struct Standing: Hashable, Sendable {
        fileprivate var journal: StoreMark
        fileprivate var ledger: StoreMark
        /// More of it may place more payments.
        fileprivate var starterCount: Int
        /// So may another home.
        fileprivate var homes: [Town]
        /// Some ties are waited for, and some settle, with the days.
        fileprivate var day: Int
    }

    /// `run`, unless nothing was written to either store since `last`, on the
    /// same day. Keep the standing returned for the next call, in memory only.
    public static func run(
        after last: Standing?, journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, homes: [Town] = [], now: Date = .now
    ) async throws -> (changes: Changes, standing: Standing) {
        let standing = Standing(
            journal: try await StoreMark(of: journal, journal.writer), ledger: try await StoreMark(of: ledger, ledger.writer),
            starterCount: catalogue.places.count, homes: homes, day: Int((now.timeIntervalSinceReferenceDate / 86_400).rounded(.down))
        )
        if standing == last { return (Changes(), standing) }
        // As it was before the run, since others may write during it. So a run that
        // changed something is followed by one more, which finds nothing to do.
        return (try await run(journal: journal, ledger: ledger, catalogue: catalogue, homes: homes, now: now), standing)
    }

    // MARK: - Another ledger

    /// After an iPhone is restored without its payments, the ledger is a new
    /// one and the visits made from the old one's payments have nothing behind
    /// them. They were visits all the same, so they become the user's: touched,
    /// which keeps `adoptPayments` from taking them away.
    private static func keepVisitsOfLostLedger(journal: JournalStore, ledger: LedgerStore, now: Date) async throws {
        guard let begun = try await ledger.begunAt() else { return }
        let known = try await journal.ledgerBegunAt()
        if let known, abs(known.timeIntervalSince(begun)) < 1 { return }
        // Before this was kept, a ledger younger than the visit gives it away.
        let made = try await journal.visits().filter { $0.isAdopted && $0.isUntouched && (known != nil || $0.createdAt < begun) }
        let there = try await ledger.entries(among: made.compactMap(\.adoptedEntryID))
        try await journal.setLedger(
            begunAt: begun, keeping: made.filter { visit in visit.adoptedEntryID.map(there.contains) != true }.map(\.id), now: now
        )
    }

    // MARK: - The user's own word

    /// Payments that could be the one behind a visit, oldest first, for a
    /// screen that lets the user pick: money that left from half an hour before
    /// the visit to three hours after it, or on its day where only the day is
    /// known. Of any category, since a new restaurant's bill has none yet. The
    /// one the visit has now is among them.
    public static func paymentsThatMayBelong(
        to visitID: Visit.ID, journal: JournalStore, ledger: LedgerStore
    ) async throws -> [VisitCandidate] {
        try check(journal, ledger)
        guard let visit = try await journal.visit(visitID), !visit.isDeleted else { throw JournalError.visitNotFound }
        return try await ledger.visitCandidates(
            around: visit.startedAt, before: visit.origin == .manual ? joinWindow : CaptureWindow.length, after: joinWindow, sameDay: sameDay,
            among: Set(try await journal.visits().map(\.id))
        )
    }

    /// The user says which payment a visit was. It stays until they say
    /// otherwise: the keeper neither moves nor removes it. A row that stood
    /// for that payment alone gives way, and another photo it was tied to
    /// loses it.
    public static func link(
        _ visitID: Visit.ID, to entryID: LedgerEntry.ID, journal: JournalStore, ledger: LedgerStore, now: Date = .now
    ) async throws {
        try check(journal, ledger)
        guard let visit = try await journal.visit(visitID), !visit.isDeleted else { throw JournalError.visitNotFound }
        try await journal.setPairing(.settled, for: visitID)
        do {
            try await ledger.linkVisit(visitID, to: entryID, now: now)
        } catch {
            try await journal.setPairing(visit.pairing, for: visitID)
            throw error
        }
        let ties = try await Ties(journal: journal, ledger: ledger, now: now)
        for other in ties.holders(of: entryID) where other.id != visitID && !other.isDeleted {
            if other.isBare {
                try await fold(other, into: visitID, journal: journal, ledger: ledger, now: now)
            } else {
                try await ledger.unlinkVisit(other.id)
                if other.pairing == .keeper { try await journal.setPairing(nil, for: other.id) }
            }
        }
    }

    /// The user says a visit has no payment, or not this one. The keeper won't
    /// look for another, and the payment is free to be a visit of its own.
    public static func unlink(_ visitID: Visit.ID, journal: JournalStore, ledger: LedgerStore) async throws {
        try check(journal, ledger)
        guard let visit = try await journal.visit(visitID), !visit.isDeleted else { throw JournalError.visitNotFound }
        try await journal.setPairing(.settled, for: visitID)
        try await ledger.unlinkVisit(visitID)
    }

    // MARK: - Pay, then shoot

    /// Ties each photo taken in a capture window to the entry that now holds
    /// the tap or message the window was opened by, wherever merging took it.
    /// A tap the ledger hasn't seen yet is tried again next time. A photo the
    /// user has already spoken for is left as they said.
    @discardableResult
    public static func linkCaptures(journal: JournalStore, ledger: LedgerStore, now: Date = .now) async throws -> [Visit.ID] {
        try check(journal, ledger)
        var linked: [Visit.ID] = []
        for window in try await journal.windowsAwaitingLink() {
            guard let visitID = window.visitID, let entryID = try await ledger.entry(holdingSourceItem: window.sourceItemID) else { continue }
            let pairing = try await journal.visit(visitID)?.pairing
            // The user spoke while the tap was on its way: their word stays.
            if pairing == .settled {
                try await journal.markWindowLinked(window.sourceItemID, now: now)
                continue
            }
            // The tap is evidence. A guess made while it was on its way gives way to it.
            if pairing == .keeper { try await journal.setPairing(nil, for: visitID) }
            try await ledger.linkVisit(visitID, to: entryID, sourceItemID: window.sourceItemID, now: now)
            try await journal.markWindowLinked(window.sourceItemID, now: now)
            linked.append(visitID)
        }
        return linked
    }

    // MARK: - Links that lost their footing

    /// A link to a visit the journal no longer has stands for nothing: the row
    /// was folded into another, or taken away with its payment and the payment
    /// came back through an undo. Cleared, the payment can be a visit again.
    ///
    /// A link to a visit the user deleted is kept on purpose. It is what says
    /// "this payment's visit was deleted" wherever merging takes the entry, so
    /// the payment is not made into a visit again, and what pays for the visit
    /// again when the delete is undone. Such a visit is on no screen and adds
    /// to no total.
    private static func clearDeadLinks(_ reading: inout Reading) async throws {
        let dead = try await reading.ties().deadLinks
        for visitID in dead { try await reading.ledger.unlinkVisit(visitID) }
        if !dead.isEmpty { reading.forget() }
    }

    /// A photo taken after a card was declined belongs to the payment that
    /// went through: the one retry at the same shop within minutes. Without
    /// this the photo shows nothing paid and the retry becomes a second visit.
    private static func moveDeclined(_ reading: inout Reading) async throws -> [Visit.ID] {
        let ledger = reading.ledger, declined = try await ledger.declinedLinkedEntries()
        guard !declined.isEmpty else { return [] }
        let ties = try await reading.ties()
        var moved: [Visit.ID] = []
        for entryID in declined.sorted(by: { $0.rawValue < $1.rawValue }) {
            // Ties the keeper worked out are worked out again further down.
            let visits = ties.holders(of: entryID).filter { !$0.isDeleted && !ties.isSoft($0) && !($0.isAdopted && $0.isUntouched) }
            guard !visits.isEmpty, let retry = try await ledger.retry(ofDeclined: entryID, within: retryWindow),
                  // Another photo's payment is not this one's retry.
                  ties.holders(of: retry).allSatisfy({ $0.isDeleted || $0.isBare || ties.isSoft($0) }) else { continue }
            for visit in visits {
                try await ledger.moveVisit(visit.id, to: retry)
                moved.append(visit.id)
            }
        }
        if !moved.isEmpty { reading.forget() }
        return moved
    }

    // MARK: - Shoot, then pay

    /// Joins photos with the payments that followed them, and takes back the
    /// joins it made before that no longer hold.
    ///
    /// By the shop: a payment whose shop the user placed joins the one photo
    /// taken at that place, within three hours after it when its time is its
    /// own, on the same day when only the day is known, and only when no other
    /// payment at that shop could be that photo's.
    ///
    /// By the clock: any other eating-out payment joins a photo only when its
    /// time is its own, it is the one photo it can follow, nothing else was
    /// paid for in those three hours, whatever its category, and the shop
    /// isn't known as, or plainly named like, another place.
    ///
    /// A visit the user added by hand is looked at as a photo is, with the
    /// three hours before it as well: its time is what they remember.
    ///
    /// Anything less is left for the user, with `paymentsThatMayBelong`.
    static func joinPayments(
        journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, now: Date = .now
    ) async throws -> (joined: [Visit.ID], unlinked: [Visit.ID]) {
        try check(journal, ledger)
        var reading = Reading(journal: journal, ledger: ledger, now: now)
        return try await joinPayments(&reading, catalogue: catalogue)
    }

    private static func joinPayments(
        _ reading: inout Reading, catalogue: SeedCatalogue
    ) async throws -> (joined: [Visit.ID], unlinked: [Visit.ID]) {
        let journal = reading.journal, ledger = reading.ledger, now = reading.now
        let ties = try await reading.ties()
        // The tap behind these is still on its way to the ledger.
        let waiting = Set(try await journal.windowsAwaitingLink().filter { $0.openedAt > now - tapPatience }.compactMap(\.visitID))
        let open = ties.live
            .filter { visit in
                visit.origin != .payment && visit.pairing != .settled && visit.startedAt >= now - settledAfter && !waiting.contains(visit.id)
                    && (ties.link(of: visit.id) == nil || ties.isSoft(visit))
            }
            .sorted { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
        guard let first = open.first, let last = open.last else { return ([], []) }

        let remembered = try await journal.rememberedShops()
        let places = try await journal.places()
        // Payments no visit holds by evidence. One the keeper tied before is
        // among them: its tie is decided again here.
        var free = try await reading.payments().filter { ties.isFree($0.entryID) }
        let paid = try await ledger.outgoingPayments(from: first.startedAt - sameDay, to: last.startedAt + max(joinWindow, sameDay))
        var photos = open
        var wanted: [Visit.ID: LedgerEntry.ID] = [:]

        func spots(_ payment: EatingOutPayment) -> [Place.ID] {
            MerchantIdentity(name: payment.merchantName).isGateway ? [] : remembered.places(for: payment.merchantKey)
        }
        func join(_ payment: EatingOutPayment, _ visit: Visit) {
            wanted[visit.id] = payment.entryID
            free.removeAll { $0.id == payment.id }
            photos.removeAll { $0.id == visit.id }
        }

        for payment in free {
            let known = spots(payment)
            let there = photos.filter { visit in visit.placeID.map(known.contains) == true && follows(payment, visit) }
            guard there.count == 1, let visit = there.first, let placeID = visit.placeID else { continue }
            // Two payments at that shop on a day with one photo: only the user knows.
            let rivals = free.count { follows($0, visit) && spots($0).contains(placeID) }
            if rivals == 1 { join(payment, visit) }
        }
        for payment in free where payment.isTimeExact && spots(payment).isEmpty {
            let before = photos.filter { inWindow(payment.occurredAt, after: $0) }
            guard before.count == 1, let visit = before.first,
                  // Anything else paid for in those hours may be the bill instead,
                  // a payment known only by its day included.
                  !paid.contains(where: { $0.id != payment.id && follows($0, visit) }),
                  !isNamedLikeAnotherPlace(payment.merchantName, than: visit.placeID, places, catalogue) else { continue }
            join(payment, visit)
        }

        var joined: [Visit.ID] = [], unlinked: [Visit.ID] = []
        for visit in open {
            let current = ties.link(of: visit.id)?.entryID
            guard current != wanted[visit.id] else {
                if current == nil, visit.pairing == .keeper {
                    try await journal.setPairing(nil, for: visit.id)
                    reading.forget()
                }
                continue
            }
            reading.forget()
            if current != nil { try await ledger.unlinkVisit(visit.id) }
            if let entryID = wanted[visit.id] {
                try await journal.setPairing(.keeper, for: visit.id)
                try await ledger.linkVisit(visit.id, to: entryID, now: now)
                joined.append(visit.id)
            } else {
                try await journal.setPairing(nil, for: visit.id)
                unlinked.append(visit.id)
            }
        }
        return (joined, unlinked)
    }

    /// Whether this payment can be the bill for that photo: made in the three
    /// hours after it, or on its day when only the day is known. For a visit
    /// added by hand, in the three hours around it.
    private static func follows(_ payment: EatingOutPayment, _ visit: Visit) -> Bool {
        payment.isTimeExact
            ? inWindow(payment.occurredAt, after: visit)
            : abs(payment.occurredAt.timeIntervalSince(visit.startedAt)) <= sameDay
    }

    private static func inWindow(_ moment: Date, after visit: Visit) -> Bool {
        // The time of a visit added by hand is the user's memory, so its bill may be from before it as well.
        let first = visit.origin == .manual ? visit.startedAt - joinWindow : visit.startedAt
        return (first...visit.startedAt + joinWindow).contains(moment)
    }

    /// The shop's name is plainly some place's, and not the one the photo was
    /// taken at. A photo whose place isn't known yet contradicts nothing, and
    /// neither does a place in a town the user can't have reached by then.
    private static func isNamedLikeAnotherPlace(
        _ name: String, than placeID: Place.ID?, _ places: [Place], _ catalogue: SeedCatalogue
    ) -> Bool {
        guard let placeID, let here = places.first(where: { $0.id == placeID })?.coordinate else { return false }
        func isNear(_ spot: Coordinate) -> Bool { spot.distance(to: here) <= Whereabouts.farAway }
        let named = places.filter { isNear($0.coordinate) && PlaceMatcher.nameLikeness(name, to: PlaceCandidate($0)) >= PlaceMatcher.fits }.map(\.id)
            + catalogue.places.filter { isNear($0.coordinate) && PlaceMatcher.nameLikeness(name, to: $0.candidate) >= PlaceMatcher.fits }.map(\.placeID)
        return !named.isEmpty && !named.contains(placeID)
    }

    // MARK: - One payment, one visit

    /// When several visits stand on one payment, one of them keeps it: the one
    /// the user chose, else a photo taken after its tap, else any photo, else
    /// the first row made. A row that stood for the payment alone goes, and
    /// what the user wrote on it or chose for it moves to the visit that stays.
    /// Another photo stays as a visit and only loses the payment.
    ///
    /// - Parameter evidenceOnly: Leaves out photos the keeper joined itself,
    ///   whose ties are about to be decided again.
    private static func foldDoubles(
        _ reading: inout Reading, evidenceOnly: Bool = false
    ) async throws -> (folded: [Visit.ID], unlinked: [Visit.ID]) {
        let journal = reading.journal, ledger = reading.ledger, now = reading.now
        let ties = try await reading.ties()
        var folded: [Visit.ID] = [], unlinked: [Visit.ID] = []
        for entryID in ties.entries {
            let visits = ties.holders(of: entryID).filter { !$0.isDeleted && !(evidenceOnly && ties.isSoft($0)) }.sorted {
                (ties.rank($0), $0.createdAt, $0.id.rawValue) < (ties.rank($1), $1.createdAt, $1.id.rawValue)
            }
            guard visits.count > 1 else { continue }
            reading.forget()
            for visit in visits.dropFirst() {
                if visit.isBare {
                    try await fold(visit, into: visits[0].id, journal: journal, ledger: ledger, now: now)
                    folded.append(visit.id)
                } else {
                    try await ledger.unlinkVisit(visit.id)
                    if visit.pairing == .keeper { try await journal.setPairing(nil, for: visit.id) }
                    unlinked.append(visit.id)
                }
            }
        }
        return (folded, unlinked)
    }

    /// Takes away a row that stood for a payment alone, after moving what the
    /// user gave it to the visit that stays. The row goes before its link: a
    /// run stopped in between leaves a link to nothing, which the next clears.
    private static func fold(_ bare: Visit, into keptID: Visit.ID, journal: JournalStore, ledger: LedgerStore, now: Date) async throws {
        if let kept = try await journal.visit(keptID), !kept.isDeleted {
            // What the user wrote on the bare row is still what they had.
            if !bare.note.isEmpty, kept.note.range(of: bare.note, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                try await journal.setNote(kept.note.isEmpty ? bare.note : "\(kept.note), \(bare.note)", for: keptID, now: now)
            }
            // And whoever the user named was there.
            let company = try await journal.companions(at: bare.id).map(\.name)
            if !company.isEmpty {
                try await journal.setCompanions(try await journal.companions(at: keptID).map(\.name) + company, at: keptID, now: now)
            }
            // And "Only me", or "Close friends", is not undone by a photo.
            if bare.isAudienceChosen, bare.audience == .onlyMe && kept.audience != .onlyMe || bare.audience == .closeFriends && kept.audience == .friends {
                try await journal.setAudience(bare.audience, chosenAt: bare.audienceChosenAt, for: keptID, now: now)
            }
        }
        try await journal.removeBareVisit(bare.id)
        try await ledger.unlinkVisit(bare.id)
    }

    // MARK: - Payments that are visits by themselves

    /// Makes eating-out payments at a known place into visits, and takes away
    /// the ones it made before that no longer should be.
    ///
    /// A place is known when the user placed the shop and that answer can mean
    /// one place here (see `Placer`), or the name is one starter place's and no
    /// other's and the user was in its city then. Which city that was is worked
    /// out in three steps, each from the ones before and none from its own:
    /// what is sure (photos, the user's word, taps with a location), then shops
    /// the user placed, unless they were clearly elsewhere, then starter places
    /// (see `Whereabouts`). So it is the same in whatever order they arrive.
    ///
    /// A visit made here stays when what said so is gone, such as a photo that
    /// was deleted or a home that was changed. One a tap's location placed
    /// stays as long as its place does. Any other goes when the user was clearly
    /// elsewhere: that day, or both before and after it. One from before towns were asked about stays.
    ///
    /// Food delivery, payments to people, declined payments and
    /// transfers are never offered by the ledger. A payment whose visit the
    /// user deleted is not made into one again, and none is made beside an
    /// unpaid photo at that place from around then: pairing those is
    /// `joinPayments`' call or the user's.
    ///
    /// A row made here that the user never touched is only ever a reflection
    /// of its payment, so it goes when the payment does. One the user wrote
    /// on, photographed or chose an audience for is theirs: it stays, and at
    /// most loses the payment.
    static func adoptPayments(
        journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, homes: [Town] = [], now: Date = .now
    ) async throws -> (adopted: [Visit.ID], removed: [Visit.ID], unlinked: [Visit.ID]) {
        try check(journal, ledger)
        var reading = Reading(journal: journal, ledger: ledger, now: now)
        return try await adoptPayments(&reading, catalogue: catalogue, homes: homes)
    }

    private static func adoptPayments(
        _ reading: inout Reading, catalogue: SeedCatalogue, homes: [Town]
    ) async throws -> (adopted: [Visit.ID], removed: [Visit.ID], unlinked: [Visit.ID]) {
        let journal = reading.journal, ledger = reading.ledger, now = reading.now
        let payments = try await reading.payments(), ties = try await reading.ties()
        let made = ties.live.filter { $0.isAdopted && $0.pairing != .settled }.sorted { $0.id.rawValue < $1.id.rawValue }
        guard !payments.isEmpty || !made.isEmpty else { return ([], [], []) }

        let places = try await journal.places()
        var placer = Placer(remembered: try await journal.rememberedShops(), places: places, catalogue: catalogue)
        // Where Shortcuts said a tap was, by the entry the tap became.
        var fixes: [LedgerEntry.ID: (fix: PlaceMatcher.Fix, tap: String)] = [:]
        for window in try await journal.windowsWithFix() {
            guard let fix = window.fix, let entryID = try await ledger.entry(holdingSourceItem: window.sourceItemID), fixes[entryID] == nil else { continue }
            fixes[entryID] = (fix, window.sourceItemID)
        }
        // And where a tap was not, for longer than its location is kept.
        var ruledOut: [LedgerEntry.ID: Set<Place.ID>] = [:]
        for tap in try await journal.ruledOutPlaces() {
            if let entryID = try await ledger.entry(holdingSourceItem: tap.sourceItemID) { ruledOut[entryID, default: []].insert(tap.placeID) }
        }
        // A photo taken there around then already is this visit.
        let unpaid = ties.live.filter { $0.origin != .payment && $0.pairing != .settled && ties.link(of: $0.id) == nil }
        func reach(_ payment: EatingOutPayment) -> TimeInterval { payment.isTimeExact ? joinWindow : sameDay }
        func isAround(_ visit: Visit, _ payment: EatingOutPayment) -> Bool {
            abs(visit.startedAt.timeIntervalSince(payment.occurredAt)) <= reach(payment)
        }

        // The row each payment has from an earlier run, the one named after it first.
        var earlier: [LedgerEntry.ID: Visit] = [:]
        for visit in made {
            guard let entryID = ties.link(of: visit.id)?.entryID ?? visit.adoptedEntryID else { continue }
            if earlier[entryID] == nil || visit.id == Visit.adopted(from: entryID) { earlier[entryID] = visit }
        }

        // Which payments should be a visit by themselves, and where.
        var wanted: [LedgerEntry.ID: Placer.Spot] = [:]
        func want(_ payment: EatingOutPayment, at spot: Placer.Spot) {
            guard !unpaid.contains(where: { $0.placeID == spot.placeID && isAround($0, payment) }) else { return }
            wanted[payment.entryID] = spot
        }
        func sighting(_ payment: EatingOutPayment, at spot: Placer.Spot) -> Whereabouts.Sighting {
            .init(at: payment.occurredAt, spot: spot.coordinate)
        }

        // First what is sure.
        var sure: [Whereabouts.Sighting] = [], named: [(payment: EatingOutPayment, spot: Placer.Spot)] = []
        for payment in payments {
            // It has a visit of another kind, or had one the user deleted.
            guard ties.holders(of: payment.entryID).allSatisfy({ !$0.isDeleted && $0.isAdopted && $0.pairing != .settled }) else { continue }
            if let own = ties.visits[Visit.adopted(from: payment.entryID)], own.isDeleted || own.pairing == .settled { continue }
            // Once a location put it somewhere it stays there, also when that is forgotten
            // and the shop has another answer by now.
            let found = fixes[payment.entryID].flatMap { placer.spot(for: payment, fix: $0.fix) }
            let old = earlier[payment.entryID].flatMap { $0.placing == .sure ? $0.placeID : nil }
            if let spot = found ?? old.flatMap({ placer.spot(at: $0) }) {
                want(payment, at: spot)
                sure.append(sighting(payment, at: spot))
                continue
            }
            if let tap = fixes[payment.entryID]?.tap {
                if let spot = placer.spot(for: payment), ruledOut[payment.entryID]?.contains(spot.placeID) != true {
                    try await journal.ruleOut(spot.placeID, forTap: tap)
                }
                continue
            }
            guard let spot = placer.spot(for: payment), ruledOut[payment.entryID]?.contains(spot.placeID) != true else { continue }
            named.append((payment, spot))
        }
        // An untouched row is its payment's reflection, which was looked at above.
        sure += Whereabouts.sightings(in: ties.live.filter { !$0.isAdopted || !$0.isUntouched }, places: places) { $0 == .sure }
        var whereabouts = Whereabouts(sightings: sure, homes: homes)
        /// Made before anybody asked which town it was in.
        func isFromBefore(_ payment: EatingOutPayment, at spot: Placer.Spot) -> Bool {
            earlier[payment.entryID].map { $0.placing == nil && $0.placeID == spot.placeID } ?? false
        }

        // Then the shops the user placed.
        var shops: [Whereabouts.Sighting] = []
        for (payment, spot) in named where spot.placing == .shop {
            let isAway = whereabouts.isClearlyAway(from: spot.coordinate, at: payment.occurredAt, isTimeExact: payment.isTimeExact)
            if !isAway { shops.append(sighting(payment, at: spot)) }
            if !isAway || isFromBefore(payment, at: spot) { want(payment, at: spot) }
        }
        whereabouts.add(shops)

        // And last the starter places.
        for (payment, spot) in named where spot.placing == .name {
            guard let city = spot.starter?.city else { continue }
            let isKept = switch whereabouts.isIn(city, at: payment.occurredAt, isTimeExact: payment.isTimeExact) {
            case .there: true
            case .unknown: earlier[payment.entryID]?.placeID == spot.placeID
            case .elsewhere: isFromBefore(payment, at: spot)
            }
            if isKept { want(payment, at: spot) }
        }

        var adopted: [Visit.ID] = [], removed: [Visit.ID] = [], unlinked: [Visit.ID] = []
        var claimed: Set<LedgerEntry.ID> = []
        // Rows the user wrote on that have no payment now.
        var orphans: [Visit] = []
        let byID = Dictionary(payments.map { ($0.entryID, $0) }, uniquingKeysWith: { first, _ in first })
        for visit in made {
            let link = ties.link(of: visit.id)
            if visit.isUntouched {
                // Named after its entry, so a run cut short finds its own work. It
                // mirrors that entry: after a merge or a corrected time it is made anew.
                if let entryID = link?.entryID ?? visit.adoptedEntryID, visit.id == Visit.adopted(from: entryID),
                   let spot = wanted[entryID], spot.placeID == visit.placeID,
                   let payment = byID[entryID], abs(visit.startedAt.timeIntervalSince(payment.occurredAt)) < 1,
                   claimed.insert(entryID).inserted {
                    if visit.placing != spot.placing, visit.placing != nil || spot.placing == .sure {
                        try await journal.setPlacing(spot.placing, for: visit.id)
                    }
                    if link == nil {
                        try await ledger.linkVisit(visit.id, to: entryID, now: now)
                        adopted.append(visit.id)
                    }
                    continue
                }
                try await journal.removeBareVisit(visit.id)
                try await ledger.unlinkVisit(visit.id)
                removed.append(visit.id)
            } else if let link {
                if byID[link.entryID] != nil, claimed.insert(link.entryID).inserted { continue }
                try await ledger.unlinkVisit(visit.id)
                unlinked.append(visit.id)
                orphans.append(visit)
            } else {
                orphans.append(visit)
            }
        }

        for payment in payments where !claimed.contains(payment.entryID) {
            guard let spot = wanted[payment.entryID] else { continue }
            let placeID = spot.placeID
            let visitID = Visit.adopted(from: payment.entryID)
            // The row the user wrote on before the payment was deleted and typed again.
            let fitting = orphans.filter { $0.id == visitID || $0.placeID == placeID && isAround($0, payment) }
            if let orphan = fitting.first(where: { $0.id == visitID }) ?? (fitting.count == 1 ? fitting.first : nil) {
                try await ledger.linkVisit(orphan.id, to: payment.entryID, now: now)
                orphans.removeAll { $0.id == orphan.id }
                adopted.append(orphan.id)
                continue
            }
            // Its own row is the user's and stands for another payment now.
            if let own = ties.visits[visitID], !removed.contains(visitID), !own.isDeleted { continue }
            if let seed = spot.starter, spot.isNew { try await journal.upsertPlace(seed.place(now: now)) }
            guard try await journal.place(placeID) != nil else { continue }
            try await journal.addVisit(
                id: visitID, at: placeID, startedAt: payment.occurredAt, origin: .payment, utcOffset: bankClock, placing: spot.placing, now: now
            )
            try await ledger.linkVisit(visitID, to: payment.entryID, now: now)
            adopted.append(visitID)
        }
        return (adopted, removed, unlinked)
    }

    /// A demo journal is never tied to real payments, or the other way round.
    private static func check(_ journal: JournalStore, _ ledger: LedgerStore) throws {
        guard journal.kind == ledger.kind else { throw JournalError.wrongJournalKind }
    }
}

// MARK: - What stands behind what

/// What a run has read so far. A step that writes forgets it, and the next one
/// that asks reads it again.
private struct Reading {
    let journal: JournalStore, ledger: LedgerStore, now: Date
    private var knownTies: Ties?
    private var knownPayments: [EatingOutPayment]?

    init(journal: JournalStore, ledger: LedgerStore, now: Date) {
        self.journal = journal
        self.ledger = ledger
        self.now = now
    }

    mutating func ties() async throws -> Ties {
        if let knownTies { return knownTies }
        let ties = try await Ties(journal: journal, ledger: ledger, now: now)
        knownTies = ties
        return ties
    }

    /// Every eating-out payment that counts.
    mutating func payments() async throws -> [EatingOutPayment] {
        if let knownPayments { return knownPayments }
        let payments = try await ledger.eatingOutPayments()
        knownPayments = payments
        return payments
    }

    mutating func forget() {
        knownTies = nil
        knownPayments = nil
    }
}

/// The visits and the ledger's links to them.
private struct Ties {
    /// Every visit the journal has, deleted ones too.
    let visits: [Visit.ID: Visit]
    private let links: [Visit.ID: VisitLink]
    private let byEntry: [LedgerEntry.ID: [Visit]]
    private let now: Date
    /// Links to visits the journal no longer has.
    let deadLinks: [Visit.ID]

    init(journal: JournalStore, ledger: LedgerStore, now: Date) async throws {
        let visits = Dictionary(uniqueKeysWithValues: try await journal.allVisits().map { ($0.id, $0) })
        let links = try await ledger.visitLinks()
        self.visits = visits
        self.links = Dictionary(uniqueKeysWithValues: links.map { ($0.visitID, $0) })
        self.byEntry = Dictionary(grouping: links.filter { visits[$0.visitID] != nil }, by: \.entryID)
            .mapValues { $0.compactMap { visits[$0.visitID] }.sorted { $0.id.rawValue < $1.id.rawValue } }
        self.now = now
        deadLinks = links.map(\.visitID).filter { visits[$0] == nil }
    }

    /// Visits that weren't deleted, in a fixed order.
    var live: [Visit] { visits.values.filter { !$0.isDeleted }.sorted { $0.id.rawValue < $1.id.rawValue } }

    /// Entries with a link, in a fixed order.
    var entries: [LedgerEntry.ID] { byEntry.keys.sorted { $0.rawValue < $1.rawValue } }

    func link(of visitID: Visit.ID) -> VisitLink? { links[visitID] }

    /// The visits linked to an entry, deleted ones too.
    func holders(of entryID: LedgerEntry.ID) -> [Visit] { byEntry[entryID] ?? [] }

    /// A photo the keeper joined to its payment by the shop or the clock, and
    /// recently enough to look at again.
    func isSoft(_ visit: Visit) -> Bool {
        visit.origin != .payment && visit.pairing == .keeper && !visit.isDeleted && links[visit.id]?.sourceItemID == nil
            && visit.startedAt >= now - JournalKeeper.settledAfter
    }

    /// No visit holds the entry by evidence or by the user's word, and none of
    /// its visits was deleted by the user. What the keeper tied itself doesn't
    /// count: that is what it decides again.
    func isFree(_ entryID: LedgerEntry.ID) -> Bool {
        holders(of: entryID).allSatisfy { !$0.isDeleted && $0.pairing != .settled && (isSoft($0) || $0.isAdopted && $0.isBare) }
    }

    /// Which of several visits on one payment keeps it. Lowest first.
    func rank(_ visit: Visit) -> Int {
        if visit.pairing == .settled { return 0 }
        if visit.isBare { return 3 }
        return links[visit.id]?.sourceItemID != nil ? 1 : 2
    }
}

// MARK: - Whether anything moved

/// How far one store has come. Each has a single connection, which counts the
/// rows it changed; SQLite says when another one wrote.
private struct StoreMark: Hashable, Sendable {
    var store: ObjectIdentifier
    var changes: Int
    var version: Int

    init(of store: some AnyObject & Sendable, _ writer: any DatabaseWriter) async throws {
        self.store = ObjectIdentifier(store)
        changes = try await writer.read { db in db.totalChangesCount }
        version = try await writer.read { db in try Int.fetchOne(db, sql: "PRAGMA data_version") ?? 0 }
    }
}

extension LedgerStore {
    /// Tells this ledger from another one in its place.
    fileprivate func begunAt() async throws -> Date? {
        try await writer.read { db in try LedgerInfo.fetchOne(db)?.createdAt }
    }

    /// Those of these entries that are here.
    fileprivate func entries(among ids: [LedgerEntry.ID]) async throws -> Set<LedgerEntry.ID> {
        try await writer.read { db in Set(try LedgerEntry.filter(ids.contains(Column("id"))).fetchAll(db).map(\.id)) }
    }
}

extension JournalStore {
    fileprivate func ledgerBegunAt() async throws -> Date? {
        try await writer.read { db in try JournalInfo.fetchOne(db)?.ledgerBegunAt }
    }

    /// Notes the ledger the journal goes with now, and in the same step makes
    /// these visits the user's own.
    fileprivate func setLedger(begunAt date: Date, keeping ids: [Visit.ID], now: Date) async throws {
        try await writer.write { db in
            for var visit in try Self.liveVisits(db, where: ids.contains(Column("id"))) {
                visit.updatedAt = max(now, visit.createdAt + 1)
                try visit.update(db)
            }
            try db.execute(sql: "UPDATE journalInfo SET ledgerBegunAt = ?", arguments: [date])
        }
    }
}

// MARK: - Where a payment was

/// Finds the place of a payment that has no photo, from its shop's name and,
/// where Shortcuts handed one over, the location of the tap.
///
/// A place is given only when it can be the only one meant:
/// - Never for a payment gateway, which stands for many shops.
/// - With a location: the one place the user gave for this shop that is near
///   it. A shop the user placed, paid at somewhere else, stays unplaced.
/// - Without one: the shop's single answer, unless the catalogue knows the
///   shop as a chain or lists several outlets by that name.
/// - A starter place nobody was asked about: only when the bank printed the
///   whole of its name, the name is more than a common word, the place is no
///   chain, and nothing else in either city's catalogue or in the journal
///   goes by a name like it. With a location, it must also be near. Without
///   one, `JournalKeeper` asks as well whether the user was in its city.
private struct Placer {
    struct Spot {
        var placeID: Place.ID
        var coordinate: Coordinate
        var placing: Visit.Placing
        /// The starter place its name means.
        var starter: SeedPlace?
        /// It isn't in the journal yet.
        var isNew = false
    }

    private let remembered: RememberedShops
    private let places: [Place.ID: Place]
    private let seedPlaces: [String: Place.ID]
    private let catalogue: SeedCatalogue
    private var outlets: [String: [SeedPlace]] = [:]
    private var starters: [String: SeedPlace?] = [:]

    init(remembered: RememberedShops, places: [Place], catalogue: SeedCatalogue) {
        self.remembered = remembered
        self.places = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        self.seedPlaces = Dictionary(places.compactMap { place in place.origin.seedID.map { ($0, place.id) } }, uniquingKeysWith: { first, _ in first })
        self.catalogue = catalogue
    }

    /// - Parameter fix: Where the tap was. Left out, the name has to do.
    mutating func spot(for payment: EatingOutPayment, fix: PlaceMatcher.Fix? = nil) -> Spot? {
        guard let answers = answers(for: payment) else { return nil }
        if let fix {
            guard answers.isEmpty else {
                let near = answers.filter { $0.coordinate.distance(to: fix.coordinate) <= fix.answerReach }
                return near.count == 1 ? Spot(placeID: near[0].id, coordinate: near[0].coordinate, placing: .sure) : nil
            }
            guard let seed = starter(named: payment.merchantName), seed.coordinate.distance(to: fix.coordinate) <= fix.farthest else { return nil }
            return spot(seed, .sure)
        }
        guard answers.isEmpty else {
            guard answers.count == 1, !isChain(payment.merchantName, at: answers[0].id) else { return nil }
            return Spot(placeID: answers[0].id, coordinate: answers[0].coordinate, placing: .shop)
        }
        return starter(named: payment.merchantName).map { spot($0, .name) }
    }

    /// A place found before with a location, as long as the journal has it.
    func spot(at placeID: Place.ID) -> Spot? {
        places[placeID].map { Spot(placeID: placeID, coordinate: $0.coordinate, placing: .sure) }
    }

    /// The places the user gave for the shop, or `nil` for a name that stands for many shops.
    private func answers(for payment: EatingOutPayment) -> [Place]? {
        let key = payment.merchantKey
        guard !key.isEmpty, MerchantIdentity(name: payment.merchantName).canBeRemembered, MerchantIdentity(name: key).canBeRemembered else { return nil }
        return remembered.places(for: key).compactMap { places[$0] }
    }

    private func spot(_ seed: SeedPlace, _ placing: Visit.Placing) -> Spot {
        let known = seedPlaces[seed.id]
        return Spot(placeID: known ?? seed.placeID, coordinate: seed.coordinate, placing: placing, starter: seed, isNew: known == nil)
    }

    /// Starter places that go by this name, or by a name it is the start of.
    private mutating func outlets(of name: String) -> [SeedPlace] {
        if let known = outlets[name] { return known }
        let found = catalogue.places.filter { PlaceMatcher.nameLikeness(name, to: $0.candidate) >= PlaceMatcher.strongName }
        outlets[name] = found
        return found
    }

    /// One answer for a chain would turn every payment at any branch into a
    /// visit to the branch that was asked about.
    private mutating func isChain(_ name: String, at placeID: Place.ID) -> Bool {
        let outlets = outlets(of: name)
        return outlets.count > 1 || outlets.contains(where: \.isChain) || catalogue.place(for: placeID)?.isChain == true
            || places[placeID]?.origin.seedID.flatMap(catalogue.place(id:))?.isChain == true
    }

    /// The one starter place a bank's name for a shop can mean, going by the
    /// name alone.
    private mutating func starter(named name: String) -> SeedPlace? {
        if let known = starters[name] { return known }
        let found = distinctStarter(named: name)
        starters[name] = .some(found)
        return found
    }

    private mutating func distinctStarter(named name: String) -> SeedPlace? {
        // The whole name, not a word of it: "Sundal" is not "Sundal Stop".
        let named = catalogue.places(named: name)
        guard named.count == 1, let seed = named.first, !seed.isChain else { return nil }
        // "Cafe" or "The Kitchen" is somebody's name in every town.
        let telling = PlaceMatcher.words(name).filter { !PlaceMatcher.common.contains($0) }
        guard telling.count > 1 || telling.joined().count >= 6 else { return nil }
        // And nothing else, here or in the other city, may be meant by it.
        guard outlets(of: name).allSatisfy({ $0.id == seed.id }) else { return nil }
        let own = seedPlaces[seed.id] ?? seed.placeID
        guard !places.values.contains(where: { $0.id != own && PlaceMatcher.nameLikeness(name, to: PlaceCandidate($0)) >= PlaceMatcher.strongName }) else {
            return nil
        }
        return seed
    }
}
