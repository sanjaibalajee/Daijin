import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Close friends: a visit they alone can read isn't there for anyone else (made-up people only)")
struct CloseFriendsTests {
    private let t = Fixture.now

    /// Me with two friends, Asha on the list and Bala not.
    private func world() async throws -> (server: ScriptedSocial, me: Handset, asha: Handset, bala: Handset) {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server)
        try await server.befriend(me, asha)
        try await server.befriend(me, bala)
        try await me.sync.setCloseFriend(asha.me, true, now: t)
        return (server, me, asha, bala)
    }

    private func read(_ phones: Handset...) async throws {
        for phone in phones { try await phone.sync.pull(now: t) }
    }

    @Test("Only a close friend gets the visit, and nobody but its owner is told whom it is for")
    func audience() async throws {
        let (server, me, asha, bala) = try await world()
        try await me.visit(note: "Quiet dosa", audience: .closeFriends)
        try await me.visit(on: Fixture.date(16, 14), note: "Filter coffee", photo: "p2")
        #expect(try await me.share().confirmed == 2)
        await server.passTwoHours()
        try await read(me, asha, bala)
        #expect(try await Set(asha.feedNotes()) == ["Quiet dosa", "Filter coffee"])
        #expect(try await bala.feedNotes() == ["Filter coffee"])

        let hers = try await asha.backend.changes(after: nil, limit: 200), his = try await bala.backend.changes(after: nil, limit: 200)
        #expect(hers.visits.count == 2 && hers.visits.allSatisfy { $0.audience == nil } && hers.closeFriends.isEmpty)
        #expect(his.visits.count == 1 && his.tombstones.isEmpty && his.closeFriends.isEmpty)
        let mine = try await me.backend.changes(after: nil, limit: 200)
        #expect(Set(mine.visits.map(\.audience)) == [.close, .friends] && mine.closeFriends == [asha.me])
        // Nor can he fetch the photo by its name.
        let quiet = try #require(mine.visits.first { $0.audience == .close }?.photoPath)
        await #expect(throws: SocialError.notFound) { try await bala.backend.fetchPhoto(at: quiet, to: bala.shelf.directory.appending(path: "x.jpg")) }
    }

    @Test("Taken off the list, a friend loses those visits and what they left on them; put on it, they get them")
    func leavingTheList() async throws {
        let (server, me, asha, bala) = try await world()
        let visit = try await me.visit(note: "Quiet dosa", audience: .closeFriends)
        try await me.share()
        await server.passTwoHours()
        try await read(asha)
        try await asha.sync.setPaw(true, on: SocialPaths.remoteID(for: visit.id), now: t)
        try await asha.sync.push(now: t)
        try await read(me)
        #expect(try await me.store.paws(on: visit.id).map(\.id) == [asha.me])

        try await me.sync.setCloseFriend(asha.me, false, now: t)
        #expect(try await me.store.closeFriends().isEmpty)
        try await read(asha, me)
        #expect(try await asha.feedNotes().isEmpty)
        #expect(try await me.store.paws(on: visit.id).isEmpty)
        #expect(try await me.store.shareStatus(of: visit.id) != .notShared)

        try await me.sync.setCloseFriend(bala.me, true, now: t)
        try await read(bala, asha)
        #expect(try await bala.feedNotes() == ["Quiet dosa"])
        #expect(try await asha.feedNotes().isEmpty)
    }

    @Test("A visit narrowed goes from everyone not on the list, widened it comes back, and only me takes it from all")
    func changingOnesMind() async throws {
        let (server, me, asha, bala) = try await world()
        let visit = try await me.visit(note: "Dosa")
        try await me.share()
        await server.passTwoHours()
        try await read(asha, bala)
        #expect(try await bala.feedNotes() == ["Dosa"])

        for (audience, hers, his) in [(Visit.Audience.closeFriends, ["Dosa"], []), (.friends, ["Dosa"], ["Dosa"]), (.onlyMe, [], [])] as [(Visit.Audience, [String], [String])] {
            try await me.journal.setAudience(audience, for: visit.id, now: t)
            #expect(try await me.share().confirmed == 1, "\(audience)")
            try await read(asha, bala)
            #expect(try await asha.feedNotes() == hers, "\(audience)")
            #expect(try await bala.feedNotes() == his, "\(audience)")
        }
    }

    @Test("The list is the server's: on another phone it is there, only friends can be on it, and it ends with the friendship")
    func theList() async throws {
        let (server, me, asha, _) = try await world()
        let second = try await Handset.joined("tablet", as: "me", on: server)
        try await read(second)
        #expect(try await second.store.closeFriends() == [asha.me])
        let stranger = try await Handset.joined("chitra", on: server)
        await #expect(throws: SocialError.notFound) { try await me.sync.setCloseFriend(stranger.me, true, now: t) }
        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await me.sync.setCloseFriend(asha.me, false, now: t) }
        #expect(try await me.store.closeFriends() == [asha.me])
        await server.setOffline(false)

        try await me.sync.removeFriend(asha.me, now: t)
        try await read(me, second)
        #expect(try await me.store.closeFriends().isEmpty)
        #expect(try await second.store.closeFriends().isEmpty)
        // Friends again, she starts off it. Her asking, since the same person can't ask twice in a week.
        try await server.befriend(asha, me)
        try await read(me)
        #expect(try await me.store.closeFriends().isEmpty)
    }

    @Test("The line about oneself goes with the card, is one line, and is held against the words like a name")
    func about() async throws {
        let (_, me, asha, _) = try await world()
        func save(_ about: String?) async throws {
            try await asha.sync.saveProfile(ProfileDraft(handle: "asha_test", displayName: "Asha", about: about, adultConfirmedAt: t, consentAt: t))
        }
        try await save("Coffee first")
        try await read(me)
        #expect(try await me.store.friends().first { $0.id == asha.me }?.about == "Coffee first")
        #expect(try await me.sync.findProfiles(handlePrefix: "asha").first?.about == "Coffee first")
        #expect(try await asha.store.myProfile()?.about == "Coffee first")
        // Not mentioned, it stays. A word the server doesn't take changes nothing.
        try await save(nil)
        let word = try #require(ScriptedSocial.blockedWords.sorted().first)
        await #expect(throws: SocialError.refused) { try await save("So \(word)") }
        #expect(try await asha.store.myProfile()?.about == "Coffee first")
        try await save("")
        try await read(me)
        #expect(try await me.store.friends().first { $0.id == asha.me }?.about == "")
    }

    @Test("Somebody the owner stopped can tell it from being signed out")
    func suspended() async throws {
        let (server, me, _, _) = try await world()
        #expect(try await me.store.myProfile()?.isSuspended == false)
        await server.suspend(me.me)
        try await read(me)
        #expect(try await me.store.myProfile()?.isSuspended == true)
        await server.unsuspend(me.me)
        try await read(me)
        #expect(try await me.store.myProfile()?.isSuspended == false)
    }

    // MARK: - In the journal

    @Test("For close friends is kept so that a version which doesn't know it shows nobody, and stays out of Spotlight")
    func journal() async throws {
        let store = try await JournalStore.fixture()
        let visit = try await store.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Quiet dosa", origin: .photo, audience: .closeFriends, moment: Spots.photo(), now: t)
        #expect(try await store.visit(visit.id)?.audience == .closeFriends)
        let kept = try await store.writer.read { db in try String.fetchOne(db, sql: "SELECT audience FROM visit") }
        #expect(kept == "onlyMe")
        #expect(try await store.findable().visits.isEmpty)
        try await store.setAudience(.friends, for: visit.id, now: t)
        #expect(try await store.visit(visit.id)?.audience == .friends)
        #expect(try await store.findable().visits.count == 1)
        try await store.setAudience(.onlyMe, for: visit.id, now: t)
        #expect(try await store.visit(visit.id)?.audience == .onlyMe)
    }

    @Test("A journal from before keeps who sees what")
    func migration() throws {
        let queue = try DatabaseQueue()
        try JournalSchema.migrator.migrate(queue, upTo: "v3.companions")
        try queue.write { db in
            for (id, audience) in [("a", "friends"), ("b", "onlyMe")] {
                try db.execute(sql: """
                    INSERT INTO visit (id, startedAt, note, origin, audience, audienceChosen, createdAt, updatedAt)
                    VALUES (?, '2026-01-02 10:00:00.000', '', 'photo', ?, 1, '2026-01-02 10:00:00.000', '2026-01-02 10:00:00.000')
                    """, arguments: [id, audience])
            }
        }
        try JournalSchema.migrator.migrate(queue)
        let visits = try queue.read { db in try Visit.order(Column("id")).fetchAll(db) }
        #expect(visits.map(\.audience) == [.friends, .onlyMe])
    }
}

@Suite("What the user is told about friends, and when not (made-up people only)")
struct NoticeChoicesTests {
    private let t = Fixture.now

    private func registration(_ device: String = "device-0001") -> PushRegistration {
        PushRegistration(deviceID: device, token: Data(repeating: 0xAB, count: 32), environment: .sandbox)
    }

    @Test("Quiet hours run past midnight, and the same time twice is none")
    func quiet() {
        let night = NoticeChoices()
        for hour in [22, 23, 0, 7] { #expect(night.isQuiet(at: Fixture.date(16, hour)), "\(hour)") }
        for hour in [8, 13, 21] { #expect(!night.isQuiet(at: Fixture.date(16, hour)), "\(hour)") }
        let nap = NoticeChoices(quietFrom: 13 * 60, quietTo: 15 * 60)
        #expect(nap.isQuiet(at: Fixture.date(16, 14)) && !nap.isQuiet(at: Fixture.date(16, 15)) && !nap.isQuiet(at: Fixture.date(16, 23)))
        let none = NoticeChoices(quietFrom: 600, quietTo: 600)
        #expect(!none.hasQuietHours && !none.isQuiet(at: Fixture.date(16, 10)))
    }

    @Test("Everything told has a kind that can be off", arguments: [
        ("ask.1", NoticeKind.requests), ("friend.1", .requests), ("visit.1", .visits), ("paw.1.2", .paws), ("want.1.2", .wants), ("plan.1", .plans),
        ("note.1", .notes), ("reply.1", .replies), ("song.1", nil),
    ])
    func kinds(id: String, kind: NoticeKind?) {
        #expect(NoticeKind(activityID: id) == kind)
        if let kind { #expect(!NoticeChoices(off: [kind]).wants(kind) && NoticeChoices().wants(kind)) }
    }

    @Test("Choices made offline wait, and another phone of the same person gets them")
    func choices() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let me = try await Handset.joined("me", on: server)
        #expect(try await me.store.noticeChoices() == NoticeChoices())
        let choices = NoticeChoices(off: [.visits], quietFrom: 0, quietTo: 0)
        await server.setOffline(true)
        try await me.sync.setNoticeChoices(choices)
        #expect(try await me.store.noticeChoices() == choices)
        await server.setOffline(false)
        #expect(await server.noticesOnServer(of: me.me) == nil)
        try await me.sync.push(now: t, force: true)
        #expect(await server.noticesOnServer(of: me.me)?.choices == choices)

        let second = try await Handset.joined("tablet", as: "me", on: server)
        try await second.sync.pull(now: t)
        #expect(try await second.store.noticeChoices() == choices)

        // Asked for once, also when there are none.
        let asha = try await Handset.joined("asha", on: server)
        try await asha.sync.pull(now: t)
        await server.forgetCalls()
        try await asha.sync.pull(now: t)
        #expect(await server.calls == [.changes, .together])
    }

    @Test("Only a phone that is sent pushes tells the server who is muted")
    func muted() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await me.store.setMuted(true, asha.me, now: t)
        try await me.sync.setNoticeChoices(NoticeChoices(off: [.paws]))
        #expect(await server.noticesOnServer(of: me.me)?.silent == [])

        try await me.sync.registerPushToken(registration())
        #expect(await server.noticesOnServer(of: me.me)?.silent == [asha.me])
        #expect(await server.noticesOnServer(of: me.me)?.choices.off == [.paws])
        try await me.store.setMuted(false, asha.me, now: t)
        try await me.sync.push(now: t)
        #expect(await server.noticesOnServer(of: me.me)?.silent == [])
    }

    @Test("This phone's token goes when notices are switched off, on signing out, and with the account")
    func token() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let me = try await Handset.joined("me", on: server)
        #expect(try await !me.store.getsPushes())
        try await me.sync.registerPushToken(registration())
        #expect(try await me.store.getsPushes())
        #expect(await server.pushDevices(of: me.me) == ["device-0001"])

        // Out of reach, it still counts as told by the server, so this is tried again.
        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await me.sync.removePushToken() }
        #expect(try await me.store.getsPushes())
        await server.setOffline(false)
        try await me.sync.removePushToken()
        #expect(try await !me.store.getsPushes())
        #expect(await server.pushDevices(of: me.me).isEmpty)

        try await me.sync.registerPushToken(registration())
        let second = try await Handset.joined("tablet", as: "me", on: server)
        try await second.sync.registerPushToken(registration("device-0002"))
        try await me.sync.signOut(now: t)
        #expect(await server.pushDevices(of: me.me) == ["device-0002"])
        try await second.sync.deleteAccount()
        #expect(await server.pushDevices(of: me.me).isEmpty)
        await #expect(throws: SocialError.signedOut) { try await me.sync.registerPushToken(registration()) }
    }

    @Test("Which of Apple's services a build is for is read from its provisioning profile")
    func environment() {
        func profile(_ value: String) -> Data {
            Data([0x30, 0x82, 0xFF]) + Data("<dict><key>aps-environment</key>\n\t\t<string>\(value)</string></dict>".utf8) + Data([0x00, 0xC3])
        }
        #expect(PushRegistration.Environment(provision: profile("development")) == .sandbox)
        #expect(PushRegistration.Environment(provision: profile("production")) == .production)
        // From the App Store there is none.
        #expect(PushRegistration.Environment(provision: nil) == .production)
    }
}
