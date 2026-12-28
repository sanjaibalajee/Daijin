import DaijinCore
import Foundation

/// A friend and their travels, from what they shared.
struct FriendTravels: Identifiable, Hashable {
    var person: SocialProfile
    var travels: Travels

    var id: SocialProfile.ID { person.id }
}

extension AppModel {
    /// Every friend who has shared a visit somewhere. A muted one is left out,
    /// here as everywhere.
    func friendsTravels() async -> [FriendTravels] {
        guard social.phase == .ready else { return [] }
        var all: [FriendTravels] = []
        for person in social.shownFriends where !social.isMuted(person.id) {
            guard let page = await social.page(of: person.id) else { continue }
            let travels = await travels(of: page)
            if !travels.isEmpty { all.append(FriendTravels(person: person, travels: travels)) }
        }
        return all
    }

    // MARK: - What the user makes of a trip

    /// Its name and its cover, together: they are changed on one page.
    @discardableResult
    func setLook(of trip: Trip, name: String, cover: Visit.ID?) async -> Bool {
        guard let journal else { return false }
        do {
            try await journal.nameTrip(trip, name)
            try await journal.setTripCover(cover, for: trip)
            journalChanged()
            return true
        } catch {
            problem = "The trip couldn’t be changed. Unlock your iPhone and try again."
            journalChanged()
            return false
        }
    }

    /// The user is looking at it, so the Journal needn't offer it again. Not
    /// worth a word when it can't be written: it is then offered once more.
    func sawTrip(_ trip: Trip) async {
        guard let journal, (try? await journal.sawTrip(trip)) != nil else { return }
        journalChanged()
    }

    // MARK: - Going there

    /// The map, over a whole town.
    func showTown(_ town: Town) {
        tab = .map
        townToShow = town
    }
}
