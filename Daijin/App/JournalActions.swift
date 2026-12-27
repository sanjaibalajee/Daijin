import DaijinCore
import Foundation
import Observation
import UIKit

/// What the Journal, the visit page and the recap ask of the model. Each
/// change is one call into the journal or `JournalKeeper`, after which every
/// screen that shows visits reloads (`journalChanged`).
///
/// The journal never learns an amount here: which payment stands behind a
/// visit is the ledger's to keep, and always goes through `JournalKeeper`.
extension AppModel {
    // MARK: - A visit

    /// What you had.
    @discardableResult
    func setNote(_ note: String, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.setNote(note, for: id) }
    }

    /// When it was. Never later than now.
    @discardableResult
    func setStart(_ date: Date, for id: Visit.ID) async -> Bool {
        let latest = now
        return await changeJournal { journal, _ in try await journal.setStart(date, for: id, latest: latest) }
    }

    /// Says where a visit was. A place found in search enters the journal here.
    @discardableResult
    func setPlace(_ place: Place, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in
            let kept = try await journal.upsertPlace(place)
            try await journal.setPlace(kept.id, for: id)
        }
    }

    /// Friends, close friends or only me. From here on the visit no longer
    /// follows the kind of place.
    @discardableResult
    func setAudience(_ audience: Visit.Audience, for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.setAudience(audience, for: id) }
    }

    /// Who was there. A note of the user's own, which stays in the journal.
    @discardableResult
    func setCompany(_ names: [String], for id: Visit.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.setCompanions(names, at: id) }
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

    // MARK: - A visit without a photo or a payment

    /// The user was there, and says so. It pairs with its payment by itself
    /// where `JournalKeeper` can be sure. One that is in the journal already
    /// isn't added again.
    @discardableResult
    func wasHere(_ place: Place, at date: Date) async -> Bool {
        var added: JournalStore.AddedByHand?
        let latest = now
        let saved = await changeJournal { journal, _ in added = try await journal.addByHand(at: place, startedAt: date, latest: latest) }
        guard saved, let added else { return false }
        guard added.undo != nil else {
            offer(VisitOffer.Toast(message: "Already in your journal", undo: nil, ledger: ledger))
            return true
        }
        visitOffer.saves += 1
        offer(VisitOffer.Toast(message: "Visit added", undo: added.undo, ledger: ledger))
        if let placeID = added.visit.placeID { visitAdded(at: placeID) }
        // Its payment may be there already. Only ever the user's own.
        if !isDemo { await keepJournal() }
        return true
    }

    // MARK: - The photo of a visit

    /// Takes the photo off a visit, which stays, and offers to bring it back.
    @discardableResult
    func removePhoto(from id: Visit.ID) async -> Bool {
        var undo: JournalUndo?
        // As for a deleted visit: friends keep it while it may come back.
        visitOffer.deleting = id
        defer { visitOffer.deleting = nil }
        let saved = await changeJournal { journal, _ in undo = try await journal.removePhoto(from: id) }
        guard saved else { return false }
        visitOffer.saves += 1
        offer(VisitOffer.Toast(message: "Photo removed", undo: undo, ledger: ledger))
        return true
    }

    /// Puts the user's own photo into the iPhone's Photos. Never a friend's.
    func saveToPhotos(_ moment: Moment) async {
        guard !moment.isSample, let file = moments.photoURL(of: moment) else { return }
        do {
            try await PhotosApp.add(file, takenAt: moment.takenAt)
            visitOffer.saves += 1
            // An Undo that is still offered matters more than being told.
            if visitOffer.toast?.undo == nil { offer(VisitOffer.Toast(message: "Saved to Photos", undo: nil, ledger: ledger)) }
        } catch {
            problem = PhotosApp.words(for: error, saving: "photo")
        }
    }

    // MARK: - A place the user added

    /// Another name, kind or spot.
    @discardableResult
    func changePlace(_ place: Place) async -> Bool {
        await changeJournal { journal, _ in try await journal.changePlace(place) }
    }

    /// Takes the place out of the journal. Its visits stay, without a place.
    @discardableResult
    func removePlace(_ id: Place.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.removePlace(id) }
    }

    /// The place has shut for good, or is open after all. A starter place enters
    /// the journal here, and its visits stay as they are either way.
    @discardableResult
    func setClosed(_ isClosed: Bool, _ place: Place) async -> Bool {
        let now = now
        return await changeJournal { journal, _ in
            if isClosed { try await journal.closePlace(place, now: now) } else { try await journal.reopenPlace(place.id) }
        }
    }

    // MARK: - Someone who was there

    /// Another name for them, at every visit.
    @discardableResult
    func renameCompanion(_ id: Companion.ID, to name: String) async -> Bool {
        await changeJournal { journal, _ in try await journal.renameCompanion(id, to: name) }
    }

    /// Two names turn out to be one person. The visits of both are theirs now.
    @discardableResult
    func mergeCompanion(_ id: Companion.ID, into other: Companion.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.mergeCompanion(id, into: other) }
    }

    /// Takes the name off every visit. The visits stay.
    @discardableResult
    func forgetCompanion(_ id: Companion.ID) async -> Bool {
        await changeJournal { journal, _ in try await journal.forgetCompanion(id) }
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
        // Before the journal says so, or friends could lose it in between.
        visitOffer.deleting = id
        defer { visitOffer.deleting = nil }
        let saved = await changeJournal { journal, _ in undo = try await journal.deleteVisit(id) }
        guard saved else { return false }
        visitOffer.saves += 1
        offer(VisitOffer.Toast(message: "Visit deleted", undo: undo, ledger: ledger))
        return true
    }

    /// Shows a message about a visit and sees to it that it goes again. The
    /// time runs here and not in a screen: one that is left would never end it.
    private func offer(_ toast: VisitOffer.Toast) {
        visitOffer.toast = toast
        visitOffer.ending?.cancel()
        // With VoiceOver, Undo has to be reached first.
        let time: Duration = toast.undo == nil ? .seconds(3) : UIAccessibility.isVoiceOverRunning ? .seconds(120) : .seconds(7)
        visitOffer.ending = Task { [weak self] in
            do { try await Task.sleep(for: time) } catch { return }
            self?.dismissVisitToast(toast.id)
        }
    }

    /// Ends the offer now, whatever time it had left.
    func endVisitOffer() {
        if let toast = visitOffer.toast { dismissVisitToast(toast.id) }
    }

    func undo(_ toast: VisitOffer.Toast) async {
        // The offer goes at once, so a second tap finds nothing to undo.
        guard let undo = toast.undo, visitOffer.toast?.id == toast.id else { return }
        visitOffer.toast = nil
        guard toast.ledger == ledger, let journal else { return }
        do {
            try await journal.undo(undo)
            journalChanged()
            // Its payment is free to be a visit by itself again.
            if undo.removesVisit, !isDemo { await keepJournal() }
        } catch JournalError.changedSinceUndo {
            // Its photo was swept meanwhile. Nothing is wrong, it is only too late.
            offer(VisitOffer.Toast(message: "Too late to undo", undo: nil, ledger: ledger))
        } catch {
            offer(toast)
            report(error, Self.journalProblem)
        }
    }

    func dismissVisitToast(_ id: VisitOffer.Toast.ID) {
        guard visitOffer.toast?.id == id else { return }
        visitOffer.toast = nil
        visitOffer.ending?.cancel()
        // Friends kept the visit for as long as it could come back.
        social.journalChanged()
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

/// The message after a visit was deleted or added, or lost its photo, and the way back. `AppModel` holds
/// the only one, so it shows wherever the user ends up.
@Observable
final class VisitOffer {
    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let undo: JournalUndo?
        let ledger: LedgerKind
    }

    fileprivate(set) var toast: Toast?
    /// The visit being deleted right now.
    @ObservationIgnored fileprivate var deleting: Visit.ID?
    @ObservationIgnored fileprivate var ending: Task<Void, Never>?
    /// Visits that may still come back. Friends keep these until the offer ends.
    var held: Set<Visit.ID> { Set([deleting, toast?.undo?.visitID].compactMap(\.self)) }
    /// Count up for the hand to feel: a change saved, and one that wasn't.
    fileprivate(set) var saves = 0
    fileprivate(set) var failures = 0

    /// Everything was erased, and there is nothing to bring back.
    func withdraw() {
        toast = nil
        ending?.cancel()
    }
}
