import Foundation
import Testing
@testable import DaijinCore

@Suite("Friends: old and new visits, reported pictures, the agreement, what the server holds, and leaving (made-up people only)")
struct SocialAccountTests {
    private let t = Fixture.now

    private func pair() async throws -> (server: ScriptedSocial, me: Handset, asha: Handset) {
        let server = ScriptedSocial(now: t, cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        try await asha.sync.pull(now: t)
        return (server, me, asha)
    }

    // MARK: - Old visits, and what is new

    @Test("A visit from more than a day ago is there at once, and waits again only with another photo")
    func oldVisits() async throws {
        let (server, me, asha) = try await pair()
        let old = try await me.visit(on: Fixture.date(14, 9), note: "Idli", photo: "p1")
        try await me.visit(on: Fixture.date(16, 13), note: "Vada", photo: "p2")
        #expect(try await me.share().confirmed == 2)
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Idli"])
        // With its picture.
        let path = try await me.paths(of: old.id)[0]
        try await asha.backend.fetchPhoto(at: path, to: asha.shelf.directory.appending(path: "copy.jpg"))

        try await me.journal.setMoment(Spots.photo("p3", at: Fixture.date(14, 9)), for: old.id, now: t + 10)
        #expect(try await me.share(now: t + 10).confirmed == 1)
        try await asha.sync.pull(now: t + 10)
        #expect(try await asha.feedNotes().isEmpty)
        await server.passTwoHours()
        try await asha.sync.pull(now: t + 7_300)
        #expect(try await asha.feedNotes() == ["Vada", "Idli"])
    }

    @Test("The visits marked as new are the ones that are counted, also one sent late from long ago")
    func newVisits() async throws {
        let (server, me, asha) = try await pair()
        try await me.visit(on: Fixture.date(16, 13), note: "Vada", photo: "p1")
        try await me.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t + 7_300)
        #expect(try await asha.store.newVisits().map(\.visit.note) == ["Vada"])
        try await asha.store.markFeedSeen(now: t + 7_300)
        #expect(try await asha.store.newVisits().isEmpty)

        await server.setNow(t + 8_000)
        try await me.visit(on: Fixture.date(2, 9), note: "Idli", photo: "p2")
        try await me.share(now: t + 8_000)
        try await asha.sync.pull(now: t + 8_000)
        #expect(try await asha.feedNotes() == ["Vada", "Idli"])
        #expect(try await asha.store.newVisits().map(\.visit.note) == ["Idli"])
        #expect(try await asha.store.badge().newVisitCount == 1)
        try await asha.store.setMuted(true, me.me, now: t)
        #expect(try await asha.store.newVisits().isEmpty)
        #expect(try await asha.store.badge().newVisitCount == 0)
    }

    // MARK: - Reports

    @Test("The picture of a reported visit stays on the server until the report is closed, whatever its owner does")
    func evidence() async throws {
        let (server, me, asha) = try await pair()
        let visit = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        try await asha.sync.report(.visit(SocialPaths.remoteID(for: visit.id), reason: "Not a place"), now: t)
        let paths = try await me.paths(of: visit.id)
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t + 10)
        // The phone isn't told, and nobody else can open it.
        #expect(try await me.share(now: t + 10).confirmed == 1)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths() == [paths[0]])
        await #expect(throws: SocialError.notFound) {
            try await asha.backend.fetchPhoto(at: paths[0], to: asha.shelf.directory.appending(path: "copy.jpg"))
        }
        await server.closeReports()
        try await me.backend.removePhotos(at: paths)
        #expect(await server.storedPaths().isEmpty)
    }

    // MARK: - Agreement and export

    @Test("Whoever agreed to an older list of what is uploaded is asked, and once they say yes no phone of theirs asks again")
    func agreement() async throws {
        let (server, me, _) = try await pair()
        #expect(try await me.store.myProfile()?.needsAgreement == false)
        await server.setConsentVersion(Agreement.version - 1, of: me.me)
        let tablet = try await Handset.joined("tablet", as: "me", on: server)
        #expect(try await tablet.store.myProfile()?.needsAgreement == true)
        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await tablet.sync.agree() }
        #expect(try await tablet.store.myProfile()?.needsAgreement == true)
        await server.setOffline(false)
        try await tablet.sync.agree()
        #expect(try await tablet.store.myProfile()?.needsAgreement == false)
        let third = try await Handset.joined("third", as: "me", on: server)
        #expect(try await third.store.myProfile()?.needsAgreement == false)
        #expect(try await third.store.session()?.consentVersion == Agreement.version)
    }

    @Test("What the server holds about the user comes as JSON, with nothing of a friend the user can't see")
    func export() async throws {
        let (server, me, asha) = try await pair()
        try await me.visit(note: "Filter coffee")
        try await me.share()
        try await asha.visit(on: Fixture.date(16, 14), note: "Quiet dosa", photo: "p2", audience: .closeFriends)
        try await asha.share()
        await server.passTwoHours()
        let data = try await me.sync.exportMe()
        let export = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(export.keys).isSuperset(of: ["profile", "visits", "friends", "plans", "notes", "replies"]))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("Filter coffee") && text.contains("asha_test") && !text.contains("Quiet dosa"))
        try await me.sync.signOut(now: t)
        await #expect(throws: SocialError.signedOut) { try await me.sync.exportMe() }
    }

    @Test("Deleting the account says whether Apple heard of it, and is done either way", arguments: [AppleOutcome.revoked, .noToken, .notConfigured, .failed])
    func appleOutcome(outcome: AppleOutcome) async throws {
        let (server, me, asha) = try await pair()
        await server.setAppleOutcome(outcome)
        #expect(try await me.sync.deleteAccount() == outcome)
        #expect(outcome.needsUser == (outcome != .revoked))
        #expect(try await me.store.contents().isEmpty)
        try await asha.sync.pull(now: t)
        #expect(try await asha.store.friends().isEmpty)
    }

    // MARK: - Profile pictures

    @Test("A profile picture that didn't come to be leaves no file on the server, refused or cut short", arguments: [SocialError.refused, .offline])
    func avatarLeftovers(error: SocialError) async throws {
        let (server, me, _) = try await pair()
        let first = try await me.shelf.uploads(forPhoto: "face", thumb: "t").photo, second = try await me.shelf.uploads(forPhoto: "other", thumb: "t").photo
        await server.fail { call, _ in call == .setAvatar ? error : nil }
        await #expect(throws: error) { try await me.sync.setAvatar(from: first) }
        // The server said no: gone at once. It said nothing: after a read, which says whether the profile points at it.
        #expect(await server.storedPaths().count == (error == .offline ? 1 : 0))
        #expect(try await me.store.myProfile()?.waitingCount == 0)
        await server.fail(nil)
        try await me.sync.pull(now: t)
        #expect(await server.storedPaths().isEmpty)

        let shown = try #require(try await me.sync.setAvatar(from: first).avatarPath)
        #expect(await server.storedPaths() == [shown])
        // The old one can't be removed just now. It goes later.
        await server.fail { call, _ in call == .removePhotos ? .offline : nil }
        let next = try #require(try await me.sync.setAvatar(from: second).avatarPath)
        #expect(await Set(server.storedPaths()) == [shown, next])
        await server.fail(nil)
        try await me.sync.pull(now: t)
        #expect(await server.storedPaths() == [next])
        try await me.sync.setAvatar(from: nil)
        #expect(await server.storedPaths().isEmpty)
    }

    @Test("Names and the line about oneself are measured as Postgres does")
    func lengths() async throws {
        let (_, me, _) = try await pair()
        func save(_ name: String, _ about: String) async throws {
            try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: name, about: about))
        }
        try await save(String(repeating: "🇮🇳", count: 20), String(repeating: "🇮🇳", count: 40))
        await #expect(throws: SocialError.refused) { try await save(String(repeating: "🇮🇳", count: 21), "") }
        await #expect(throws: SocialError.refused) { try await save("Me", String(repeating: "🇮🇳", count: 41)) }
    }
}
