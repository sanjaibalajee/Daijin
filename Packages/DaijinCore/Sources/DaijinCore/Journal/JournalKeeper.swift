import Foundation

/// Keeps the journal and the ledger in step.
///
/// They are two files with no transaction across them, so every function here
/// is made of steps that are each safe to repeat: stopped anywhere and run
/// again, it ends in the same place. Nothing here reads or writes an amount.
public enum JournalKeeper {
    /// What one run did, by visit.
    public struct Changes: Hashable, Sendable {
        /// Photos taken in a capture window, tied to the payment that opened it.
        public var linked: [Visit.ID] = []
        /// Visits made from a payment alone, dropped because a photo of the
        /// same payment is the visit.
        public var folded: [Visit.ID] = []
        /// Photos taken first, joined by the payment that followed.
        public var joined: [Visit.ID] = []
        /// Payments at a known place, taken in as visits.
        public var adopted: [Visit.ID] = []

        public var isEmpty: Bool { linked.isEmpty && folded.isEmpty && joined.isEmpty && adopted.isEmpty }
    }

    /// A restaurant's bill follows the photo within this.
    public static let joinWindow: TimeInterval = 3 * 3600
    /// A payment known only by its day may belong to any hour of it.
    static let sameDay: TimeInterval = 12 * 3600
    /// How long a photo taken in a capture window waits for the tap behind it
    /// to reach the ledger, before the clock may pair it with a payment instead.
    static let tapPatience: TimeInterval = 86_400
    /// A name this close to a starter place's is that place: every word the bank
    /// printed is in it, and they are at least half of its name.
    static let strongName = 0.85

    /// Everything, in the order that lets each step see the one before.
    @discardableResult
    public static func run(
        journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, now: Date = .now
    ) async throws -> Changes {
        Changes(
            linked: try await linkCaptures(journal: journal, ledger: ledger, now: now),
            folded: try await foldDoubles(journal: journal, ledger: ledger, now: now),
            joined: try await joinPayments(journal: journal, ledger: ledger, now: now),
            adopted: try await adoptPayments(journal: journal, ledger: ledger, catalogue: catalogue, now: now)
        )
    }

    // MARK: - Pay, then shoot

    /// Ties each photo taken in a capture window to the entry that now holds
    /// the tap or message the window was opened by, wherever merging took it.
    /// A tap the ledger hasn't seen yet is tried again next time.
    @discardableResult
    public static func linkCaptures(journal: JournalStore, ledger: LedgerStore, now: Date = .now) async throws -> [Visit.ID] {
        try check(journal, ledger)
        var linked: [Visit.ID] = []
        for window in try await journal.windowsAwaitingLink() {
            guard let visitID = window.visitID, let entryID = try await ledger.entry(holdingSourceItem: window.sourceItemID) else { continue }
            try await ledger.linkVisit(visitID, to: entryID, sourceItemID: window.sourceItemID, now: now)
            try await journal.markWindowLinked(window.sourceItemID, now: now)
            linked.append(visitID)
        }
        return linked
    }

    /// One payment is one visit. When a payment was taken in by itself and its
    /// photo arrives after all, or two reports of it merge, the photo stays and
    /// the bare row goes. The ledger's link is left alone, so the payment is
    /// never taken in again.
    @discardableResult
    public static func foldDoubles(journal: JournalStore, ledger: LedgerStore, now: Date = .now) async throws -> [Visit.ID] {
        try check(journal, ledger)
        let shared = Dictionary(grouping: try await ledger.visitLinks(), by: \.entryID).values
            .filter { $0.count > 1 }
            .sorted { $0[0].entryID.rawValue < $1[0].entryID.rawValue }
        var folded: [Visit.ID] = []
        for links in shared {
            var visits: [Visit] = []
            for link in links {
                if let visit = try await journal.visit(link.visitID), !visit.isDeleted { visits.append(visit) }
            }
            visits.sort { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }
            let bare = visits.filter { $0.origin == .payment && $0.moment == nil }
            guard visits.count > 1, !bare.isEmpty else { continue }
            // With no photo among them, the first one made is the visit.
            let kept = visits.first { $0.moment != nil || $0.origin == .photo } ?? visits[0]
            for visit in bare where visit.id != kept.id {
                // What the user wrote on the bare row is still what they had.
                if !visit.note.isEmpty, try await journal.visit(kept.id)?.note.isEmpty == true {
                    try await journal.setNote(visit.note, for: kept.id, now: now)
                }
                _ = try await journal.deleteVisit(visit.id, now: now)
                folded.append(visit.id)
            }
        }
        return folded
    }

    // MARK: - Shoot, then pay

    /// Joins a photo with the payment that followed it.
    ///
    /// A payment whose shop the user placed before joins the one photo taken at
    /// that place: within three hours after it when its time is exact, on the
    /// same day when only the day is known. Any other payment joins by the clock
    /// alone, and only when it has an exact time, one photo it can follow and no
    /// other payment that could follow that photo.
    @discardableResult
    public static func joinPayments(journal: JournalStore, ledger: LedgerStore, now: Date = .now) async throws -> [Visit.ID] {
        try check(journal, ledger)
        var payments = try await ledger.unlinkedEatingOutPayments()
        guard !payments.isEmpty else { return [] }
        let linked = Set(try await ledger.visitLinks().map(\.visitID))
        // The tap behind these is still on its way to the ledger.
        let waiting = Set(try await journal.windowsAwaitingLink().filter { $0.openedAt > now - tapPatience }.compactMap(\.visitID))
        var photos = try await journal.visits().filter { $0.origin == .photo && !linked.contains($0.id) && !waiting.contains($0.id) }
        let remembered = try await journal.rememberedShops()
        var joined: [Visit.ID] = []

        func join(_ payment: EatingOutPayment, _ visit: Visit) async throws {
            try await ledger.linkVisit(visit.id, to: payment.entryID, now: now)
            payments.removeAll { $0.id == payment.id }
            photos.removeAll { $0.id == visit.id }
            joined.append(visit.id)
        }

        for payment in payments {
            guard let placeID = remembered[payment.merchantKey] else { continue }
            let there = photos.filter { $0.placeID == placeID && follows(payment, $0) }
            guard there.count == 1, let visit = there.first else { continue }
            // Two payments at that shop on a day with one photo: only the user knows.
            let rivals = payments.count { remembered[$0.merchantKey] == placeID && follows($0, visit) }
            if rivals == 1 { try await join(payment, visit) }
        }
        for payment in payments where payment.isTimeExact && remembered[payment.merchantKey] == nil {
            let before = photos.filter { follows(payment, $0) }
            guard before.count == 1, let visit = before.first else { continue }
            let rivals = payments.count { inWindow($0.occurredAt, after: visit) }
            if rivals == 1 { try await join(payment, visit) }
        }
        return joined
    }

    /// Whether this payment can be the bill for that photo.
    private static func follows(_ payment: EatingOutPayment, _ visit: Visit) -> Bool {
        payment.isTimeExact
            ? inWindow(payment.occurredAt, after: visit)
            : abs(payment.occurredAt.timeIntervalSince(visit.startedAt)) <= sameDay
    }

    private static func inWindow(_ moment: Date, after visit: Visit) -> Bool {
        (visit.startedAt...visit.startedAt + joinWindow).contains(moment)
    }

    // MARK: - Payments that are visits by themselves

    /// Turns eating-out payments at a known place into visits: a shop the user
    /// placed before, or a name that fits exactly one starter place and no chain.
    /// Food delivery, payments to people and everything else are never offered
    /// by the ledger. A visit the user deleted is not made again.
    @discardableResult
    public static func adoptPayments(
        journal: JournalStore, ledger: LedgerStore, catalogue: SeedCatalogue = .empty, now: Date = .now
    ) async throws -> [Visit.ID] {
        try check(journal, ledger)
        let payments = try await ledger.unlinkedEatingOutPayments()
        guard !payments.isEmpty else { return [] }
        let linked = Set(try await ledger.visitLinks().map(\.visitID))
        let remembered = try await journal.rememberedShops()
        let candidates = catalogue.places.map(\.candidate)
        var visits = try await journal.visits()
        var byName: [String: SeedPlace?] = [:]
        var adopted: [Visit.ID] = []

        for payment in payments {
            // Named after the entry, so a run cut short finds its own work.
            let visitID = Visit.ID("pay.\(payment.entryID.rawValue)")
            if let known = try await journal.visit(visitID) {
                guard !known.isDeleted else { continue }
                try await ledger.linkVisit(visitID, to: payment.entryID, now: now)
                adopted.append(visitID)
                continue
            }

            var placeID = remembered[payment.merchantKey]
            if placeID == nil {
                let seed: SeedPlace?
                if let asked = byName[payment.merchantName] {
                    seed = asked
                } else {
                    seed = starterPlace(named: payment.merchantName, in: catalogue, candidates)
                    byName[payment.merchantName] = .some(seed)
                }
                if let seed { placeID = try await journal.upsertPlace(seed.place(now: now)).id }
            }
            guard let placeID, try await journal.place(placeID) != nil else { continue }

            // A photo taken there around then already is this visit. Pairing
            // them is `joinPayments`' call or the user's, not a second row.
            let reach = payment.isTimeExact ? joinWindow : sameDay
            let hasPhoto = visits.contains {
                $0.placeID == placeID && !linked.contains($0.id) && abs($0.startedAt.timeIntervalSince(payment.occurredAt)) <= reach
            }
            guard !hasPhoto else { continue }

            let visit = try await journal.addVisit(id: visitID, at: placeID, startedAt: payment.occurredAt, origin: .payment, now: now)
            try await ledger.linkVisit(visitID, to: payment.entryID, now: now)
            visits.append(visit)
            adopted.append(visitID)
        }
        return adopted
    }

    /// The one starter place a bank's name for a shop can mean.
    private static func starterPlace(named name: String, in catalogue: SeedCatalogue, _ candidates: [PlaceCandidate]) -> SeedPlace? {
        guard case .winner(let id) = PlaceMatcher.match(fix: nil, shopName: name, candidates: candidates),
              let seed = catalogue.place(for: id), !seed.isChain,
              PlaceMatcher.nameLikeness(name, to: seed.candidate) >= strongName else { return nil }
        return seed
    }

    /// A demo journal is never tied to real payments, or the other way round.
    private static func check(_ journal: JournalStore, _ ledger: LedgerStore) throws {
        guard journal.kind == ledger.kind else { throw JournalError.wrongJournalKind }
    }
}
