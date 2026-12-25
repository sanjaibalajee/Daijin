import DaijinCore
import Foundation
import Observation

/// What the Journal, the visit page and the recap ask of the model. Each
/// change is one call into the journal or `JournalKeeper`, after which every
/// screen that shows visits reloads (`journalChanged`).
///
/// The journal never learns an amount here: which payment stands behind a
/// visit is the ledger's to keep, and always goes through `JournalKeeper`.
extension AppModel {
    /// "Visit deleted", and the way back.
    var visitOffer: VisitOffer { .shared }

    // MARK: - A visit

    /// What you had.
    @discardableResult
    func setNote(_ note: String, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.setNote(note, for: id) }
    }

    /// Says where a visit was. A place found in search enters the journal here.
    @discardableResult
    func setPlace(_ place: Place, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in
            let kept = try await journal.upsertPlace(place)
            try await journal.setPlace(kept.id, for: id)
        }
    }

    /// "Only me", or back to friends. From here on the visit no longer follows
    /// the kind of place.
    @discardableResult
    func setOnlyMe(_ onlyMe: Bool, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.setAudience(onlyMe ? .onlyMe : .friends, for: id) }
    }

    /// The user says which payment a visit was.
    @discardableResult
    func linkPayment(_ entryID: LedgerEntry.ID, to id: Visit.ID) async -> Bool {
        let saved = await changeJournal { journal, ledger in
            try await JournalKeeper.link(id, to: entryID, journal: journal, ledger: ledger)
        }
        if saved { visitOffer.saves += 1 }
        return saved
    }

    /// The user says a visit has no payment, or not this one.
    @discardableResult
    func unlinkPayment(from id: Visit.ID) async -> Bool {
        await changeJournal { journal, ledger in
            try await JournalKeeper.unlink(id, journal: journal, ledger: ledger)
        }
    }

    // MARK: - A payment that has no place yet

    /// The user says where an eating-out payment was. It becomes a visit there,
    /// and the answer is remembered for the shop, so its next payment finds
    /// the place by itself.
    @discardableResult
    func place(_ payment: EatingOutPayment, at place: Place) async -> Bool {
        var landed: Place.ID?
        let saved = await changeJournal { journal, ledger in
            let kept = try await journal.upsertPlace(place)
            let visit = try await journal.addVisit(at: kept.id, startedAt: payment.occurredAt, origin: .payment)
            do {
                try await JournalKeeper.link(visit.id, to: payment.entryID, journal: journal, ledger: ledger)
            } catch {
                // A row that stands for a payment is nothing without it.
                _ = try? await journal.deleteVisit(visit.id)
                throw error
            }
            landed = kept.id
            // Only a help for next time. The visit stands without it.
            _ = try? await journal.rememberShop(payment.merchantKey, at: kept.id)
        }
        guard saved else { return false }
        visitOffer.saves += 1
        if let landed { visitAdded(at: landed) }
        // The keeper may now place the shop's other payments. Only ever the user's own.
        if !isDemo { await takeInWaiting() }
        return true
    }

    // MARK: - Delete and undo

    /// Takes a visit off every screen and offers to bring it back. Its photo
    /// stays on disk until a sweep passes it, which also ends the offer.
    @discardableResult
    func removeVisit(_ id: Visit.ID) async -> Bool {
        var undo: JournalUndo?
        let saved = await changeJournal { journal, _ in undo = try await journal.deleteVisit(id) }
        guard saved else { return false }
        visitOffer.saves += 1
        visitOffer.toast = VisitOffer.Toast(message: "Visit deleted", undo: undo, ledger: ledger)
        return true
    }

    func undo(_ toast: VisitOffer.Toast) async {
        // The offer goes at once, so a second tap finds nothing to undo.
        guard let undo = toast.undo, visitOffer.toast?.id == toast.id else { return }
        visitOffer.toast = nil
        guard toast.ledger == ledger, let journal else { return }
        do {
            try await journal.undo(undo)
            journalChanged()
        } catch JournalError.changedSinceUndo {
            // Its photo was swept meanwhile. Nothing is wrong, it is only too late.
            visitOffer.toast = VisitOffer.Toast(message: "Too late to undo", undo: nil, ledger: ledger)
        } catch {
            visitOffer.toast = toast
            report(error, Self.journalProblem)
        }
    }

    func dismissVisitToast(_ id: VisitOffer.Toast.ID) {
        if visitOffer.toast?.id == id { visitOffer.toast = nil }
    }

    // MARK: - Shared

    private static let journalProblem = "Your journal couldn’t be changed. Unlock your iPhone and try again. Nothing was changed."

    /// One change to the journal on screen and the ledger beside it. Returns
    /// whether it was saved, and says why when it wasn't.
    private func changeJournal(_ change: (JournalStore, LedgerStore) async throws -> Void) async -> Bool {
        guard let journal, let store, journal.kind == store.kind else { return false }
        do {
            try await change(journal, store)
            journalChanged()
            return true
        } catch {
            visitOffer.failures += 1
            report(error, (error as? JournalError)?.errorDescription ?? Self.journalProblem)
            // What is on screen may be older than what is in the file now.
            journalChanged()
            return false
        }
    }
}

/// The message after a visit was deleted. One for the whole app, like the
/// model it stands beside, so it shows wherever the user ends up.
@Observable
final class VisitOffer {
    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let undo: JournalUndo?
        let ledger: LedgerKind
    }

    static let shared = VisitOffer()

    fileprivate(set) var toast: Toast?
    /// Count up for the hand to feel: a change saved, and one that wasn't.
    fileprivate(set) var saves = 0
    fileprivate(set) var failures = 0
}
