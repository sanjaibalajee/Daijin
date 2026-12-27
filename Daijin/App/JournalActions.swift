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
        let latest = clock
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
        let latest = clock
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
    @discardableResult
    func saveToPhotos(_ moment: Moment) async -> Bool {
        guard !moment.isSample, let file = moments.photoURL(of: moment) else { return false }
        do {
            try await PhotosApp.add(file, takenAt: moment.takenAt)
            visitOffer.saves += 1
            // An Undo that is still offered matters more than being told.
            if visitOffer.toast?.canUndo != true { offer(VisitOffer.Toast(message: "Saved to Photos", undo: nil, ledger: ledger)) }
            return true
        } catch {
            problem = PhotosApp.words(for: error, saving: "photo")
            return false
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
        let now = clock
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

    /// The payment was no visit: a tiffin, a canteen, somebody's treat. It stays in
    /// Money, and the Journal no longer asks where it was.
    @discardableResult
    func setNotVisit(_ payment: EatingOutPayment) async -> Bool {
        await perform("Not a visit") { try await $0.setNotVisit(payment.entryID) }
    }

    /// The same for everything paid at this shop, from now on too.
    @discardableResult
    func neverVisit(shopOf payment: EatingOutPayment) async -> Bool {
        await perform("\(payment.merchantName) is never a visit") { try await $0.neverVisit(shopOf: payment.entryID) }
    }

    // MARK: - Want to go

    /// Takes a place off "Want to go" and offers to put it back. A friend who heard
    /// of the wish is told once that offer has ended.
    func takeOffWantToGo(_ place: Place) async {
        guard await changeJournal({ journal, _ in try await journal.unsavePlace(place.id) }) else { return }
        visitOffer.saves += 1
        offer(VisitOffer.Toast(message: "Taken off your list", undo: nil, ledger: ledger, putBack: { [weak self] in
            await self?.changeJournal { journal, _ in try await journal.savePlace(place.id) }
        }, ended: { [weak self] in
            await self?.social.withdrawWants(at: place)
        }))
    }

    // MARK: - Recently deleted

    /// Brings back a visit from the last thirty days. Friends lost it, so it is
    /// "Only me" until the user shares it again.
    @discardableResult
    func restoreVisit(_ id: Visit.ID) async -> Bool {
        endVisitOffer()
        let now = clock
        guard await changeJournal({ journal, _ in try await journal.restoreDeletedVisit(id, now: now) }) else { return false }
        visitOffer.saves += 1
        offer(VisitOffer.Toast(message: "Back in your journal, only for you", undo: nil, ledger: ledger))
        // Its payment may have become a visit by itself meanwhile.
        if !isDemo { await keepJournal() }
        return true
    }

    /// Removes deleted visits and their photos now instead of after thirty days.
    @discardableResult
    func deleteForGood(_ ids: [Visit.ID]) async -> Bool {
        endVisitOffer()
        let moments = moments, now = clock
        return await changeJournal { journal, _ in
            let names = try await journal.deleteForGood(ids, now: now)
            // Whatever stays on disk now is taken by the next sweep.
            guard !names.isEmpty, (try? await moments.remove(names)) != nil else { return }
            try await journal.didSweep(names)
        }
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
        // The one before it is over now.
        if let last = visitOffer.toast?.ended { Task { await last() } }
        visitOffer.toast = toast
        visitOffer.ending?.cancel()
        // With VoiceOver, Undo has to be reached first.
        let time: Duration = !toast.canUndo ? .seconds(3) : UIAccessibility.isVoiceOverRunning ? .seconds(120) : .seconds(7)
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
        guard toast.canUndo, visitOffer.toast?.id == toast.id else { return }
        visitOffer.toast = nil
        guard toast.ledger == ledger, let journal else { return }
        if let putBack = toast.putBack { return await putBack() }
        guard let undo = toast.undo else { return }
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
        let ended = visitOffer.toast?.ended
        visitOffer.toast = nil
        visitOffer.ending?.cancel()
        if let ended { Task { await ended() } }
        // Friends kept the visit for as long as it could come back.
        social.journalChanged()
    }

    // MARK: - Shared

    private static var journalProblem: String { "Your journal couldn’t be changed. \(tryAgain) Nothing was changed." }

    /// What may help after a file couldn't be read or written. Being locked is a
    /// reason only while the iPhone is.
    static var tryAgain: String {
        UIApplication.shared.isProtectedDataAvailable ? "Try again." : "Unlock your iPhone and try again."
    }

    /// A page couldn't read what it shows. A page with nothing on it says so itself
    /// (`showsFailure`), for which this returns `true`. Over what is there already it is an alert.
    func couldNotLoad(_ what: String, isBlank: Bool) -> Bool {
        if !isBlank { problem = "\(what) couldn’t be loaded. \(Self.tryAgain)" }
        return isBlank
    }

    /// When a visit was, in a list: "Today, 9:14 AM", by the clock where it was.
    func visitTime(_ visit: Visit) -> String { photoTime(visit.shownStart) }

    /// The user's towns and trips, from visits and places a page has read already.
    func travels(records: JournalRecords) async throws -> Travels {
        guard let journal else { return .none }
        await loadAtlas()
        // The sample person lives where the sample says, not where the user does.
        return try await journal.travels(atlas: atlas, homes: isDemo ? [] : homeTowns.compactMap(atlas.town), calendar: calendar, records: records)
    }

    /// One change to the journal on screen and the ledger beside it. Returns
    /// whether it was saved, and says why when it wasn't.
    @discardableResult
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

extension Visit {
    /// When it began, as a moment that prints here what the clock there showed.
    var shownStart: Date { localStart(in: .autoupdatingCurrent) }
}

extension SharePhoto {
    /// The same for a photo on a picture to share.
    var shownStart: Date {
        guard let timeZone else { return startedAt }
        return startedAt + Double(timeZone.secondsFromGMT(for: startedAt) - TimeZone.autoupdatingCurrent.secondsFromGMT(for: startedAt))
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
        /// The way back for what isn't a visit, such as a place taken off a list.
        var putBack: (() async -> Void)?
        /// What waited for the message to end without an Undo.
        var ended: (() async -> Void)?

        var canUndo: Bool { undo != nil || putBack != nil }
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
