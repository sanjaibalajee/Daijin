import Foundation
import Testing
@testable import DaijinCore

@Suite("Reported people, being found, refused visits and what the server holds back (made-up people only)")
struct PeopleSafetyTests {
    private let t = Fixture.now

    private func server(settle: TimeInterval = 0) -> ScriptedSocial { ScriptedSocial(now: Fixture.now, cast: .none, settle: settle) }

    private func card(_ phone: Handset, _ name: String) -> SocialProfile {
        SocialProfile(id: phone.me, handle: "\(name)_test", displayName: name.capitalized)
    }

    // MARK: - A reported person

    @Test("Everything of a reported friend is gone at once, stays gone after signing in again, and is back when the user says so")
    func reportedFriend() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        try await server.befriend(me, bala)
        let own = try await me.visit(photo: "p1")
        try await asha.visit(note: "Idli", photo: "p2")
        try await bala.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p3")
        for phone in [me, asha, bala] { try await phone.share() }
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: SocialPaths.remoteID(for: own.id), now: t)
        try await asha.sync.setWant(true, on: SocialPaths.remoteID(for: own.id), now: t)
        try await asha.sync.push(now: t)
        try await asha.sync.send(.leaveNote(NoteDraft(readerID: me.me, spot: TogetherPlace(Spots.tiffin), text: "Try the podi")), now: t)
        try await asha.sync.send(.setFavourites([TogetherPlace(Spots.kiosk)]), now: t)
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        #expect(try await Set(me.feedNotes()) == ["Idli", "Vada"])
        #expect(try await me.store.notes().sealed.count == 1)

        try await me.sync.report(.profile(asha.me, reason: "Pretending"), now: t)
        func expectGone() async throws {
            #expect(try await me.feedNotes() == ["Vada"])
            #expect(try await me.store.friendPage(asha.me)?.visits.isEmpty == true)
            #expect(try await me.store.friendVisits(at: Spots.kiosk).allSatisfy { $0.author.id == bala.me })
            #expect(try await me.store.friendSpots(beyond: []).allSatisfy { !$0.people.contains { $0.id == asha.me } })
            #expect(try await me.store.sharedByFriends().map(\.author.id) == [bala.me])
            #expect(try await me.store.activity().allSatisfy { $0.profile.id != asha.me })
            #expect(try await me.store.paws(on: own.id).isEmpty)
            #expect(try await me.store.item(SocialPaths.remoteID(for: own.id))?.visit.reactions.isEmpty == true)
            #expect(try await me.store.notes() == NoteBox())
            #expect(try await me.store.favourites(of: asha.me).isEmpty)
            #expect(try await me.store.toldPlaces().allSatisfy { $0.friend.id != asha.me })
            #expect(try await me.sync.findProfiles(handlePrefix: "asha").isEmpty)
            #expect(try await me.store.hiddenPeople().map(\.id) == [asha.me])
        }
        try await expectGone()
        #expect(try await me.store.badge().newVisitCount == 1)
        // They are still a friend, are told nothing, and another read brings nothing back.
        try await me.sync.pull(now: t)
        try await expectGone()
        #expect(try await me.store.friends().map(\.id) == [asha.me, bala.me])
        #expect(try await asha.store.friends().map(\.id) == [me.me])

        // Signed out and in again, as with a report.
        try await me.sync.signOut(now: t)
        #expect(try await me.store.hiddenPeople().isEmpty)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.pull(now: t)
        try await me.share()
        #expect(try await me.feedNotes() == ["Vada"])

        try await me.store.show(asha.me)
        #expect(try await Set(me.feedNotes()) == ["Idli", "Vada"])
        #expect(try await me.store.notes().sealed.count == 1)
        #expect(try await me.store.paws(on: own.id).map(\.id) == [asha.me])
        #expect(try await me.sync.findProfiles(handlePrefix: "asha").count == 1)
    }

    @Test("Somebody who only asked, or was only found, is gone from requests and the search, and the list says who it was")
    func reportedStranger() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await asha.sync.requestFriend(me.me, now: t)
        try await me.sync.pull(now: t)
        #expect(try await me.store.badge().requestCount == 1)
        try await me.sync.report(.profile(asha.me, reason: "Pretending"), now: t)
        #expect(try await me.store.requests().incoming.isEmpty)
        #expect(try await me.store.badge().requestCount == 0)

        try await me.sync.report(.profile(bala.me, reason: "Pretending"), of: card(bala, "bala"), now: t + 1)
        #expect(try await me.sync.findProfiles(handlePrefix: "bala").isEmpty)
        #expect(try await me.store.hiddenPeople().map(\.handle) == ["bala_test", "asha_test"])
        #expect(try await me.store.hiddenPeople().map(\.displayName) == ["Bala", "Asha"])

        // Blocked, they are on that list and no longer on this one.
        try await me.sync.block(asha.me, now: t)
        #expect(try await me.store.hiddenPeople().map(\.id) == [bala.me])
        try await me.sync.eraseEverything()
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        #expect(try await me.store.hiddenPeople().isEmpty)
    }

    @Test("A report the server didn't take hides nobody, and a phone that gets pushes has it leave the hidden out")
    func hidingAndNotices() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await me.sync.report(.profile(asha.me, reason: "Pretending"), now: t) }
        #expect(try await me.store.hiddenPeople().isEmpty)
        await server.setOffline(false)

        try await me.sync.registerPushToken(PushRegistration(deviceID: "device-0001", token: Data(repeating: 1, count: 32), environment: .sandbox))
        try await me.sync.report(.profile(asha.me, reason: "Pretending"), now: t)
        #expect(await server.noticesOnServer(of: me.me)?.silent == [asha.me])
        try await me.store.show(asha.me)
        try await me.sync.push(now: t)
        #expect(await server.noticesOnServer(of: me.me)?.silent == [])
    }

    // MARK: - Found by search

    @Test("Whoever doesn't want to be found is there for friends and an invitation, and for no search")
    func findable() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        #expect(try await me.store.myProfile()?.isFindable == true)
        #expect(try await bala.sync.findProfiles(handlePrefix: "me_test").map(\.id) == [me.me])

        try await me.sync.setFindable(false)
        #expect(try await me.store.myProfile()?.isFindable == false)
        #expect(try await bala.sync.findProfiles(handlePrefix: "me_test").isEmpty)
        #expect(try await asha.sync.findProfiles(handlePrefix: "me_test").map(\.id) == [me.me])
        #expect(try await bala.sync.invitedProfile(handle: "me_test")?.id == me.me)
        #expect(try await bala.sync.invitedProfile(handle: "me_tes") == nil)
        // A new name leaves it as it was, and asking works as ever.
        try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: "Me Again"))
        #expect(try await bala.sync.findProfiles(handlePrefix: "me_test").isEmpty)
        #expect(try await bala.sync.requestFriend(me.me, now: t) == .pending)
        #expect(try await bala.sync.findProfiles(handlePrefix: "me_test").count == 1)

        // Blocked, an invitation opens nothing either.
        try await me.sync.block(bala.me, now: t)
        #expect(try await bala.sync.invitedProfile(handle: "me_test") == nil)

        // Another phone of the same person knows it, also when it was switched since.
        let tablet = try await Handset.joined("tablet", as: "me", on: server)
        #expect(try await tablet.store.myProfile()?.isFindable == false)
        try await me.sync.setFindable(true)
        try await tablet.sync.restore(now: t)
        #expect(try await tablet.store.myProfile()?.isFindable == true)

        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await me.sync.setFindable(false) }
        #expect(try await me.store.myProfile()?.isFindable == true)
    }

    // MARK: - Refused

    @Test("The user can send a refused visit once more as it is, and a refused change leaves what friends have")
    func retrying() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit(note: "Idli")
        try await me.share()
        try await me.journal.setNote("what a moron", for: visit.id, now: t + 1)
        #expect(try await me.share(now: t + 1).refused == 1)
        #expect(try await me.store.shareStatus(of: visit.id) == .refused)
        #expect(await server.rows(of: me.me).map(\.note) == ["Idli"])
        #expect(try await me.store.myProfile()?.sharedVisitCount == 1)

        try await me.sync.retry(visit.id)
        #expect(try await me.store.shareStatus(of: visit.id) == .waiting)
        #expect(try await me.sync.push(now: t + 2).refused == 1)
        #expect(try await me.store.shareStatus(of: visit.id) == .refused)

        // Taking it back is not held up by it.
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t + 3)
        #expect(try await me.share(now: t + 3).confirmed == 1)
        #expect(await server.rows(of: me.me).isEmpty)
    }

    @Test("A photo that can't be made ready is tried a few times and then given up")
    func lostPhoto() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit(photo: "missing")
        for number in 1...SocialSync.triesBeforeRefused {
            #expect(try await me.store.shareStatus(of: visit.id) == (number == 1 ? .notShared : .waiting))
            #expect(try await me.share(force: true).refused == 1)
        }
        #expect(try await me.store.shareStatus(of: visit.id) == .refused)
        #expect(try await me.share(force: true) == SocialSync.PushOutcome())
    }

    @Test("Past a day's limit a visit waits and goes the day after")
    func tooMany() async throws {
        var limits = ScriptedSocial.Limits()
        limits.placeUpsertsPerDay = 1
        let server = ScriptedSocial(now: Fixture.now, cast: .none, limits: limits)
        let me = try await Handset.joined("me", on: server)
        try await me.visit(photo: "p1")
        #expect(try await me.share().confirmed == 1)
        let second = try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p2")
        #expect(try await me.share() == SocialSync.PushOutcome(refused: 1, waiting: 1))
        #expect(try await me.store.shareStatus(of: second.id) == .waiting)
        await server.advance(by: 86_400)
        #expect(try await me.sync.push(now: t + 86_400) == SocialSync.PushOutcome(confirmed: 1))
    }

    @Test("While the account is stopped nothing is sent and nothing counts as refused; afterwards all of it goes")
    func suspended() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let first = try await me.visit(note: "Idli", photo: "p1")
        try await me.share()
        await server.suspend(me.me)
        // Not told yet, so this one is refused.
        let second = try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p2")
        #expect(try await me.share().refused == 1)
        try await me.sync.pull(now: t)
        #expect(try await me.store.shareStatus(of: first.id) == .suspended)
        #expect(try await me.store.shareStatus(of: second.id) == .suspended)

        let third = try await me.visit(on: Fixture.date(16, 16), note: "Dosa", photo: "p3")
        try await me.journal.setAudience(.onlyMe, for: first.id, now: t + 1)
        await server.forgetCalls()
        #expect(try await me.share(now: t + 1, force: true) == SocialSync.PushOutcome(waiting: 2))
        #expect(await server.calls.isEmpty)
        #expect(try await me.store.shareStatus(of: third.id) == .suspended)

        await server.unsuspend(me.me)
        try await me.sync.pull(now: t + 2)
        #expect(try await me.sync.push(now: t + 2).confirmed == 3)
        #expect(await Set(server.rows(of: me.me).map(\.note)) == ["Vada", "Dosa"])
    }

    @Test("A visit hidden after reports says so to its owner")
    func hiddenVisit() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        for name in ["asha", "bala", "chitra"] {
            let friend = try await Handset.joined(name, on: server)
            try await server.befriend(friend, me)
            try await friend.sync.report(.visit(SocialPaths.remoteID(for: visit.id), reason: "Not a place"), now: t)
        }
        try await me.sync.pull(now: t)
        #expect(try await me.store.shareStatus(of: visit.id) == .hidden)
    }

    @Test("A feed cut at a number holds that many that show, so a shorter one is all there is")
    func feedLimit() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await asha.visit(on: Fixture.date(14, 9), note: "Idli", photo: "p1")
        try await asha.visit(on: Fixture.date(15, 9), note: "Vada", photo: "p2")
        let newest = try await asha.visit(on: Fixture.date(16, 9), note: "Dosa", photo: "p3")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        func notes(_ limit: Int) async throws -> [String?] {
            try await me.store.feed(calendar: Fixture.calendar, limit: limit).flatMap(\.items).map(\.visit.note)
        }
        #expect(try await notes(2) == ["Dosa", "Vada"])
        try await me.sync.report(.visit(SocialPaths.remoteID(for: newest.id), reason: "Not a place"), now: t)
        #expect(try await notes(2) == ["Vada", "Idli"])
        #expect(try await notes(3) == ["Vada", "Idli"])
    }

    // MARK: - The whole journal at once

    @Test("Looking at the whole journal queues every visit once, takes back what is gone and leaves what is held")
    func wholeJournal() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        var visits: [Visit] = []
        for number in 0..<40 {
            visits.append(try await me.visit(
                at: number.isMultiple(of: 2) ? Spots.kiosk : Spots.garage, on: Fixture.date(1 + number % 14, 9, number), note: "Dosa \(number)", photo: "p\(number)"
            ))
        }
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 40)
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 0)
        #expect(try await me.sync.push(now: t).confirmed == 40)
        #expect(await Set(server.storedPlaces().compactMap(\.reference.name)) == [Spots.kiosk.name, Spots.garage.name])

        let kept = visits[0].id, taken = visits[1].id, gone = visits[2].id
        for id in [kept, taken] { try await me.journal.setAudience(.onlyMe, for: id, now: t + 1) }
        try await me.journal.writer.write { db in try db.execute(sql: "DELETE FROM visit WHERE id = ?", arguments: [gone]) }
        #expect(try await me.sync.noteAll(in: me.journal, holding: { [kept] }, now: t + 1) == 2)
        #expect(try await me.store.shareStatus(of: kept) == .shared)
        #expect(try await me.store.shareStatus(of: taken) == .removing)
        #expect(try await me.store.shareStatus(of: gone) == .removing)
    }

    // MARK: - The server's two seconds

    @Test("What the server holds back for two seconds comes with the read after that: a visit just shared, one that just turned visible, and a new friend's earlier ones")
    func settling() async throws {
        let server = server(settle: 2)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)

        let own = try await me.visit()
        #expect(try await me.share().confirmed == 1)
        try await me.sync.pull(now: t)
        #expect(try await me.store.ownVisibleVisits(asOf: .distantFuture).isEmpty)
        await server.advance(by: 3)
        try await me.sync.pull(now: t)
        #expect(try await me.store.ownVisibleVisits(asOf: .distantFuture).map(\.id) == [SocialPaths.remoteID(for: own.id)])

        // A friend reads in the very second it turns visible, and once more.
        await server.advance(by: ScriptedSocial.visibilityDelay - 2)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
        await server.advance(by: 3)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee"])

        // Shared long before the two became friends, by somebody whose phone has read already.
        try await bala.sync.pull(now: t)
        try await me.sync.requestFriend(bala.me, now: t)
        try await bala.sync.acceptFriend(me.me, now: t)
        #expect(try await bala.store.friends().map(\.id) == [me.me])
        #expect(try await bala.feedNotes().isEmpty)
        await server.advance(by: 3)
        try await bala.sync.pull(now: t)
        #expect(try await bala.feedNotes() == ["Filter coffee"])
    }

    // MARK: - Words

    @Test("Abuse is found as a word of its own, however it is dressed up", arguments: [
        // As `people_safety_test.sql` has them.
        "what the fuck", "FUCK!", "fuuuuck", "f\u{200B}u\u{AD}ck", "fück", "fu\u{0441}k", "F\u{03C5}CK", "ｆｕｃｋ", "5lut", "b1tch", "a$$hole",
        "chutiya", "CHUTIYAAA", "chut1y4", "bh3nch0d", "madarch0d!!", "thevdiya", "sulemaga", "lanja", "thayoli", "niggger", "fuck_you", "gandu99",
    ])
    func abuse(text: String) {
        for usage in [ScriptedSocial.Usage.handle, .name, .text] { #expect(ScriptedSocial.hasBannedWord(text, usage), "\(text)") }
    }

    @Test("Names, towns and dishes that hold such a word, or nearly are one, go through", arguments: [
        "Assam", "Dikshit", "cockles", "Pho Phuc", "Chutney", "Shital", "Scunthorpe", "Niger", "Chutia", "Poori masala", "Table 455", "Kutti story",
        "Lauda", "Sunni", "Maine Coon", "Gandhi Nagar", "Basundi", "Pundit", "Mudda phulka", "Therapist", "Kaffir lime", "Wankhede", "Mirchi 100!",
        "Мама", "सुबह की चाय", "காபி", "",
    ])
    func harmless(text: String) {
        #expect(!ScriptedSocial.hasBannedWord(text, .text), "\(text)")
        #expect(!ScriptedSocial.hasBannedWord(text, .name), "\(text)")
    }
}
