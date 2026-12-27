import Foundation
import Testing
@testable import DaijinCore

@Suite("Friends: taking a visit back, and what a phone forgets (made-up people only)")
struct SocialTakeBackTests {
    private let t = Fixture.now
    private let calendar = Fixture.calendar

    private func server() -> ScriptedSocial {
        ScriptedSocial(now: Fixture.now, cast: .none)
    }

    private func uploads(in calls: [ScriptedSocial.Call]) -> Int {
        calls.count { if case .upload = $0 { true } else { false } }
    }

    // MARK: - Taking back

    @Test("\"Only me\" and a delete made while signed out still take the visit back on the server, files and all")
    func takenBackWithoutAnOutboxRow() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let coffee = try await me.visit(photo: "p1")
        let idli = try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p3")
        #expect(try await me.share().confirmed == 3)
        #expect(await server.storedPaths().count == 6)

        // Signed out, the outbox is gone, and the user changes their mind about two of them.
        try await me.sync.signOut(now: t)
        #expect(try await me.store.contents().isEmpty)
        try await me.journal.setAudience(.onlyMe, for: coffee.id, now: t)
        _ = try await me.journal.deleteVisit(idli.id, now: t)
        #expect(try await me.sync.note(coffee.id, in: me.journal, now: t) == .notShared)
        #expect(await server.rows(of: me.me).count == 3)

        // Signed in again, the first round reads what the server has and takes back what this phone would not share now.
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        await server.forgetCalls()
        let round = try await me.sync.refresh(journal: me.journal, now: t)
        #expect(round.pull?.visitCount == 3 && round.push == SocialSync.PushOutcome(confirmed: 2))
        #expect(await server.rows(of: me.me).map(\.note) == ["Vada"])
        #expect(await Set(server.deletedVisitIDs()) == [SocialPaths.remoteID(for: coffee.id), SocialPaths.remoteID(for: idli.id)])
        #expect(await server.storedPaths().count == 2)
        // Nothing was sent a second time to do it.
        #expect(await uploads(in: server.calls) == 0)
        #expect(try await me.store.shareStatus(of: coffee.id) == .notShared)
        #expect(try await me.store.myProfile()?.sharedVisitCount == 1)

        // Doing it again changes nothing.
        await server.forgetCalls()
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome())
        #expect(await server.calls == [.changes, .together])

        // "Not my earlier visits" at the next sign-in leaves the ones already up where they are.
        try await me.sync.signOut(now: t)
        let bonda = try await me.visit(on: Fixture.date(16, 16), note: "Bonda", photo: "p4")
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        // Also before the question about them is answered: backing out there takes nothing back.
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome())
        try await me.sync.setSharesEarlierVisits(false, keepingShared: true, now: t)
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome())
        #expect(await server.rows(of: me.me).map(\.note) == ["Vada"])
        #expect(try await me.store.shareStatus(of: bonda.id) == .notShared)
        // Switched off later, on purpose, they go.
        try await me.sync.setSharesEarlierVisits(false, now: t)
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
    }

    @Test("A visit waiting to be taken back is still taken back after the session lapsed, and by nobody else", arguments: [false, true])
    func tombstoneOutlivesTheSession(sharedAgain: Bool) async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        try await me.share()
        let row = try #require(try await me.store.outboxRow(visit.id))
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        await server.setOffline(true)
        #expect(try await me.share().stoppedBy == .offline)
        #expect(try await me.store.shareStatus(of: visit.id) == .removing)

        // The session ends before the server heard. All that is kept is what it is still owed.
        try? await me.backend.signOut()
        #expect(try await me.sync.restore(now: t) == nil)
        let left = try await me.store.contents()
        #expect(left.hasNoSession && !left.isEmpty)
        #expect(left.owed.map(\.remoteID) == [row.remoteID] && left.owed.first?.tombstone == true && left.owed.first?.userID == me.me)
        #expect(left.owed.first?.paths == [row.wanted.photoPath, row.wanted.thumbPath].sorted())
        await server.setOffline(false)
        #expect(await server.rows(of: me.me).count == 1)

        // Someone else signs in on this phone. Nothing of the first person's is sent as them, and it is still kept.
        try await me.sync.signIn(with: .scripted("guest"), sharingEarlierVisits: false, now: t)
        try await me.sync.saveProfile(ProfileDraft(handle: "guest_test", displayName: "Guest", adultConfirmedAt: t, consentAt: t))
        await server.forgetCalls()
        #expect(try await me.sync.push(now: t) == SocialSync.PushOutcome())
        #expect(await server.calls.isEmpty)
        #expect(try await me.store.myProfile()?.waitingCount == 0)
        try await me.sync.signOut(now: t)
        #expect(try await me.store.contents().owed.count == 1)
        #expect(await server.rows(of: me.me).count == 1)

        // The first person again. What was owed goes before anything else.
        if sharedAgain { try await me.journal.setAudience(.friends, for: visit.id, now: t + 60) }
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 60)
        #expect(try await me.store.myProfile()?.waitingCount == 1)
        await server.forgetCalls()
        let round = try await me.sync.refresh(journal: me.journal, now: t + 60)
        #expect(try await me.store.contents().owed.isEmpty)
        #expect(await server.deletedVisitIDs() == (sharedAgain ? [] : [row.remoteID]))
        if sharedAgain {
            // Taken back, then sent whole again under new names: the old files are gone and the two hours start over.
            let again = try #require(try await me.store.outboxRow(visit.id))
            #expect(round.push == SocialSync.PushOutcome(confirmed: 2))
            let calls = await server.calls
            #expect(calls.prefix(4) == [.changes, .together, .push(row.remoteID), .removePhotos] && calls.count == 7)
            #expect(Set(calls.dropFirst(4).prefix(2)) == [.upload(again.wanted.photoPath), .upload(again.wanted.thumbPath)] && calls.last == .push(row.remoteID))
            #expect(await server.storedPaths() == [again.wanted.photoPath, again.wanted.thumbPath].sorted())
            #expect(again.wanted.photoPath != row.wanted.photoPath)
            #expect(await server.rows(of: me.me).first.map { $0.visibleAt > t + 7_200 } == true)
        } else {
            #expect(round.push == SocialSync.PushOutcome(confirmed: 1))
            #expect(await server.calls == [.changes, .together, .push(row.remoteID), .removePhotos])
            #expect(await server.rows(of: me.me).isEmpty)
            #expect(await server.storedPaths().isEmpty)
        }
        #expect(try await me.sync.refresh(journal: me.journal, now: t + 60).push == SocialSync.PushOutcome())
    }

    @Test("Signing out sends what was waiting to be taken back first, and a picture changed but not yet sent is not left up")
    func signOutTakesBackFirst() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let coffee = try await me.visit(photo: "p1")
        let idli = try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        let vada = try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p3")
        try await me.share()
        let old = try await me.paths(of: idli.id)

        // One taken back, one given another picture, one new: none of it sent yet.
        try await me.journal.setAudience(.onlyMe, for: coffee.id, now: t)
        try await me.journal.setMoment(Spots.photo("p9", at: Fixture.date(16, 14)), for: idli.id, now: t)
        let dosa = try await me.visit(on: Fixture.date(16, 16), note: "Dosa", photo: "p4")
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 3)

        // Signing out sends the tombstone and nothing else.
        await server.forgetCalls()
        try await me.sync.signOut(now: t)
        #expect(await server.calls == [.push(SocialPaths.remoteID(for: coffee.id)), .removePhotos, .signOut])
        #expect(await server.rows(of: me.me).compactMap(\.note).sorted() == ["Idli", "Vada"])
        #expect(await server.storedPaths().count == 4)
        // The visit whose picture changed still shows the old one there. That is owed a take-back; the new visit owes nothing.
        let left = try await me.store.contents()
        #expect(left.hasNoSession && left.owed.map(\.remoteID) == [SocialPaths.remoteID(for: idli.id)] && left.owed.first?.tombstone == true)
        #expect(Set(old).isSubset(of: left.owed.first?.paths ?? []))

        // Next time, the old picture comes down before the visit goes up again with the new one.
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        let round = try await me.sync.refresh(journal: me.journal, now: t)
        #expect(round.push.confirmed == 3 && round.push.waiting == 0)
        let now = try await me.paths(of: idli.id)
        let others = try await me.paths(of: vada.id) + me.paths(of: dosa.id)
        #expect(now.count == 2 && Set(now).isDisjoint(with: old))
        #expect(await Set(server.storedPaths()) == Set(now + others))
        #expect(await server.rows(of: me.me).compactMap(\.note).sorted() == ["Dosa", "Idli", "Vada"])
        #expect(try await me.store.contents().owed.isEmpty)
    }

    @Test("What an earlier session owed is taken back, and the visit shared since goes up again even when the first try drops", arguments: [false, true])
    func owedRemovalIsNotADeleteElsewhere(readFails: Bool) async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        try await me.share()
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        await server.setOffline(true)
        try await me.share()
        try? await me.backend.signOut()
        _ = try await me.sync.restore(now: t)
        await server.setOffline(false)
        try await me.journal.setAudience(.friends, for: visit.id, now: t + 60)

        // Signed in again. The tombstone goes, and the pictures that follow don't.
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t + 60)
        await server.fail { call, _ in
            if case .upload = call { return SocialError.offline }
            return nil
        }
        try await me.sync.refresh(journal: me.journal, now: t + 60)
        #expect(try await me.store.contents().owed.isEmpty)
        #expect(await server.rows(of: me.me).isEmpty)

        // "Keep to myself" is about the visits never shared, and this one was.
        try await me.sync.setSharesEarlierVisits(false, keepingShared: true, now: t + 60)
        if readFails { await server.fail { call, _ in call == .changes ? .offline : nil } } else { await server.fail(nil) }
        _ = try? await me.sync.refresh(journal: me.journal, now: t + 4_000, force: true)
        await server.fail(nil)
        try await me.sync.refresh(journal: me.journal, now: t + 8_000, force: true)
        #expect(await server.rows(of: me.me).map(\.note) == ["Filter coffee"])
        #expect(try await me.store.shareStatus(of: visit.id) == .shared)
        #expect(try await me.journal.visit(visit.id)?.audience != .onlyMe)
    }

    @Test("The files of a visit that never got through are removed once its writer is back")
    func filesOfAFirstUpload() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        await server.fail { call, _ in
            if case .push = call { return SocialError.offline }
            return nil
        }
        #expect(try await me.share().isOffline)
        #expect(await server.storedPaths().count == 2)
        try? await me.backend.signOut()
        #expect(try await me.sync.restore(now: t) == nil)
        #expect(try await me.store.contents().owed.first?.paths.count == 2)

        await server.fail(nil)
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        try await me.sync.refresh(journal: me.journal, now: t)
        #expect(await server.storedPaths().isEmpty)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(try await me.store.contents().owed.isEmpty)
    }

    @Test("Deleting an account forgets what was owed for it, and not what someone else on this phone still owes")
    func deletedAccountKeepsOthersDebts() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let visit = try await me.visit()
        try await me.share()
        try await me.journal.setAudience(.onlyMe, for: visit.id, now: t)
        await server.setOffline(true)
        try await me.sync.note(visit.id, in: me.journal, now: t)
        try? await me.backend.signOut()
        _ = try await me.sync.restore(now: t)
        await server.setOffline(false)

        try await me.sync.signIn(with: .scripted("guest"), sharingEarlierVisits: false, now: t)
        try await me.sync.saveProfile(ProfileDraft(handle: "guest_test", displayName: "Guest", adultConfirmedAt: t, consentAt: t))
        try await me.sync.deleteAccount()
        let left = try await me.store.contents()
        #expect(left.hasNoSession && left.owed.map(\.userID) == [me.me] && left.profiles.isEmpty && left.outbox.isEmpty)
    }

    @Test("Shared again and taken back within the two hours, a visit still leaves the friend who read it before")
    func secondTakeBackReachesFriends() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let visit = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee"])

        for audience in [Visit.Audience.onlyMe, .friends, .onlyMe] {
            try await me.journal.setAudience(audience, for: visit.id, now: t)
            try await me.share()
        }
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes().isEmpty)
    }

    @Test("A picture whose visit is taken back while it is being fetched is not kept")
    func fetchedTooLate() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let coffee = try await asha.visit(photo: "a1")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let path = try #require(try await asha.paths(of: coffee.id).last)
        #expect(try await me.store.shows(path))
        // The server still hands it over, and this phone has heard that she took it back.
        _ = try await me.store.forget(asha.me)
        #expect(try await !me.store.shows(path))
        await #expect(throws: SocialError.notFound) { try await me.sync.photo(at: path) }
        #expect(!me.hasCached(path))
    }

    @Test("Erased while offline, a visit that was taken back is still taken back when the same person signs in again")
    func eraseKeepsWhatIsOwed() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let coffee = try await me.visit(photo: "p1")
        try await me.share()
        try await me.journal.setAudience(.onlyMe, for: coffee.id, now: t)

        await server.setOffline(true)
        #expect(try await me.sync.note(coffee.id, in: me.journal, now: t) == .removalQueued)
        try await me.sync.signOut(now: t)
        try await me.sync.eraseEverything(keepingOwed: true)
        try await me.journal.eraseAllRecords()
        await server.setOffline(false)
        // Identifiers and paths are all that is left on this phone.
        let left = try await me.store.contents()
        #expect(left.owed.count == 1 && left.visits.isEmpty && left.profiles.isEmpty && left.outbox.isEmpty)
        #expect(await server.rows(of: me.me).count == 1)

        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        try await me.sync.refresh(journal: me.journal, now: t)
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
        #expect(try await me.store.contents().owed.isEmpty)

        // Erased for good, nothing stays.
        try await me.sync.eraseEverything()
        #expect(try await me.store.contents().isEmpty)
    }

    @Test("A session this phone knows nothing about keeps what the server already has, and nothing else of before")
    func unknownSessionKeepsEarlierShares() async throws {
        let server = server()
        let me = try await Handset.make("me", on: server)
        let old = try await me.visit(on: Fixture.date(14, 13), note: "Old", photo: "p1")
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: false, now: t)
        try await me.sync.saveProfile(ProfileDraft(handle: "me_test", displayName: "Me", adultConfirmedAt: t, consentAt: t))
        let new = try await me.visit(on: t + 60, note: "New", photo: "p2")
        await server.advance(by: 120)
        #expect(try await me.share(now: t + 120).confirmed == 1)

        // The social file is lost while the session lives on.
        let store = try SocialStore.inMemory(now: t)
        let sync = SocialSync(store: store, backend: me.backend, photos: me.shelf)
        #expect(try await sync.restore(now: t + 300)?.handle == "me_test")
        await server.forgetCalls()
        let round = try await sync.refresh(journal: me.journal, now: t + 300)
        // Nobody took "New" back, so it stays; nobody shared "Old", so it stays home.
        #expect(round.pull?.visitCount == 1 && round.push == SocialSync.PushOutcome())
        let calls = await server.calls
        #expect(calls == [.changes, .together], "\(calls) \(round.push)")
        #expect(await server.rows(of: me.me).map(\.note) == ["New"])
        #expect(try await store.shareStatus(of: new.id) == .shared)
        #expect(try await store.shareStatus(of: old.id) == .notShared)

        // The user's own answer replaces the guess.
        try await sync.setSharesEarlierVisits(false, now: t + 400)
        #expect(try await sync.refresh(journal: me.journal, now: t + 400).push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
    }

    @Test("A visit shared from a journal this phone no longer has is listed, and taken back when the user says")
    func sharedElsewhere() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        try await me.visit(photo: "p1")
        try await me.visit(on: Fixture.date(16, 14), note: "Idli", photo: "p2")
        try await me.share()
        try await me.sync.signOut(now: t)
        try await me.journal.eraseAllRecords()
        try await me.journal.upsertPlace(Spots.kiosk)
        try await me.visit(on: Fixture.date(16, 15), note: "Vada", photo: "p3")

        // One phone can't tell that another phone's visits are unwanted, so it asks.
        try await me.sync.signIn(with: .scripted("me"), sharingEarlierVisits: true, now: t)
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).count == 3)
        try await me.sync.pull(now: t)
        let elsewhere = try await me.sync.sharedElsewhere(than: me.journal)
        #expect(elsewhere.map(\.note) == ["Idli", "Filter coffee"])

        #expect(try await me.sync.withdraw(elsewhere[0].id, now: t) == .removalQueued)
        #expect(try await me.sync.withdraw(elsewhere[0].id, now: t) == .unchanged)
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).compactMap(\.note).sorted() == ["Filter coffee", "Vada"])
        #expect(await server.storedPaths().count == 4)
        #expect(try await me.sync.sharedElsewhere(than: me.journal).map(\.note) == ["Filter coffee"])
    }

    // MARK: - Who sees what by default

    @Test("A place of no known kind is \"Only me\" until the user says otherwise, and a visit shared under the old default is taken back")
    func otherPlacesStayHome() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server)
        let clinic = Place(
            id: .init("clinic"), name: "Corner Clinic", coordinate: Spots.mylapore.moved(north: 300), category: .other, origin: .manual,
            createdAt: Fixture.date(1)
        )
        try await me.journal.upsertPlace(clinic)
        let visit = try await me.visit(at: clinic, note: "Check-up", photo: "p1")
        #expect(visit.audience == .onlyMe && !visit.isAudienceChosen)

        // As an earlier version would have sent it, when any place that wasn't a bar was shared.
        let remote = SocialPaths.remoteID(for: visit.id)
        let before = VisitUpload(
            id: remote, place: PlaceReference(clinic), visitedAt: visit.startedAt, note: "Check-up",
            photoPath: SocialPaths.photo(user: me.me, visit: remote, token: "abc123def456"),
            thumbPath: SocialPaths.thumb(user: me.me, visit: remote, token: "abc123def456")
        )
        let files = try await me.shelf.uploads(forPhoto: "p1", thumb: "p1.thumb")
        try await me.backend.uploadPhoto(from: files.photo, to: before.photoPath)
        try await me.backend.uploadPhoto(from: files.thumb, to: before.thumbPath)
        try await me.backend.push(.visit(before))
        #expect(await server.rows(of: me.me).map(\.note) == ["Check-up"])

        // The next round takes it back.
        #expect(try await me.sync.refresh(journal: me.journal, now: t).push == SocialSync.PushOutcome(confirmed: 1))
        #expect(await server.rows(of: me.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
        #expect(await server.deletedVisitIDs() == [remote])
        #expect(try await me.store.shareStatus(of: visit.id) == .notShared)

        // Sharing it is the user's choice.
        try await me.journal.setAudience(.friends, for: visit.id, now: t)
        #expect(try await me.share().confirmed == 1)
        #expect(await server.rows(of: me.me).map(\.note) == ["Check-up"])
    }

    // MARK: - Apple places

    @Test("At an Apple place friends get the identifier and where the photo was taken, and nothing of Apple's")
    func applePlaces() async throws {
        let starter = SeedPlace(id: "che_0042", name: "Made-up Meals", category: .restaurant, coordinate: Spots.mylapore.moved(north: 900), city: .chennai)
        let server = ScriptedSocial(now: Fixture.now, catalogue: SeedCatalogue(places: [starter]), cast: .none)
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let spot = Spots.mylapore.moved(north: 40)
        func found(_ id: String, _ name: String) -> Place {
            Place(
                id: .init(id), name: name, coordinate: Spots.mylapore.moved(north: 2_000), category: .cafe, origin: .apple, appleID: "I1A2B3C4D5",
                createdAt: Fixture.date(1)
            )
        }
        let hers = found("hers", "Apple's Name For It")
        try await asha.journal.upsertPlace(hers)
        let visit = try await asha.journal.addVisit(
            at: hers.id, startedAt: Fixture.date(16, 13), note: "Cortado", origin: .photo, moment: Spots.photo("a1", at: Fixture.date(16, 13), where: spot),
            now: Fixture.date(16, 13)
        )
        #expect(try await asha.share().confirmed == 1)

        // The server's row: an identifier and a city.
        let reference = PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", city: "chennai")
        #expect(await server.storedPlaces().map(\.reference).filter { $0.provider == .apple } == [reference])
        #expect(try await asha.store.outboxRow(visit.id)?.wanted.place == reference)

        // What a friend's phone has to show the place with.
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let item = try #require(try await me.store.feed(calendar: calendar).first?.items.first)
        #expect(item.applePlaceID == "I1A2B3C4D5" && item.place.reference == reference)
        #expect(item.placeName == nil && item.coordinate == spot && item.visit.placeLabel == nil)
        let page = try #require(try await me.store.friendPage(asha.me))
        #expect(page.places.map(\.applePlaceID) == ["I1A2B3C4D5"] && page.places.first?.name == nil && page.places.first?.coordinate == spot)
        // "You've both been here" goes by the identifier, whatever each phone calls the place.
        #expect(try await me.store.companions(at: found("mine", "My name for it")).map(\.profile.handle) == ["asha_test"])
        #expect(try await me.store.companions(at: Spots.kiosk).isEmpty)

        // A starter place still comes with the catalogue's name and spot.
        try await asha.journal.upsertPlace(starter.place(now: t))
        try await asha.visit(at: starter.place(now: t), on: Fixture.date(16, 14), note: "Meals", photo: "a2")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let meals = try #require(try await me.store.feed(calendar: calendar).first?.items.first { $0.visit.note == "Meals" })
        #expect(meals.applePlaceID == nil && meals.placeName == "Made-up Meals" && meals.coordinate == starter.coordinate)
        #expect(try await asha.store.outboxRow(visit.id)?.sent?.place == reference)
    }

    // MARK: - Friends' pictures

    @Test("A friend's pictures leave this phone with the reason for having them: a delete, an ended friendship, a block")
    func friendsPicturesGo() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        let bala = try await Handset.joined("bala", on: server), chitra = try await Handset.joined("chitra", on: server)
        for friend in [asha, bala, chitra] { try await server.befriend(me, friend) }
        let coffee = try await asha.visit(note: "Filter coffee", photo: "a1")
        let idli = try await asha.visit(on: Fixture.date(16, 14), note: "Idli", photo: "a2")
        let thali = try await bala.visit(note: "Thali", photo: "b1")
        let dosa = try await chitra.visit(note: "Dosa", photo: "c1")
        for friend in [asha, bala, chitra] { try await friend.share() }
        await server.passTwoHours()
        try await me.sync.pull(now: t)

        func fetched(_ visit: Visit, of friend: Handset) async throws -> [String] {
            let paths = try await friend.paths(of: visit.id)
            for path in paths { _ = try await me.sync.photo(at: path) }
            return paths
        }
        let coffeeFiles = try await fetched(coffee, of: asha), idliFiles = try await fetched(idli, of: asha)
        let thaliFiles = try await fetched(thali, of: bala), dosaFiles = try await fetched(dosa, of: chitra)
        #expect((coffeeFiles + idliFiles + thaliFiles + dosaFiles).filter(me.hasCached).count == 8)

        // She deletes one visit: its two pictures go with the tombstone, and nothing else does.
        _ = try await asha.journal.deleteVisit(coffee.id, now: t)
        try await asha.share()
        #expect(try await me.sync.pull(now: t).tombstoneCount == 1)
        #expect(coffeeFiles.filter(me.hasCached).isEmpty && (idliFiles + thaliFiles + dosaFiles).filter(me.hasCached).count == 6)

        // She ends the friendship from her phone: the next read here removes the rest of hers.
        try await asha.sync.removeFriend(me.me, now: t)
        try await me.sync.pull(now: t)
        #expect(idliFiles.filter(me.hasCached).isEmpty && (thaliFiles + dosaFiles).filter(me.hasCached).count == 4)

        // A block removes his at once, even if the read that follows fails.
        await server.fail { call, _ in call == .changes ? .offline : nil }
        try await me.sync.block(bala.me, now: t)
        #expect(thaliFiles.filter(me.hasCached).isEmpty && dosaFiles.filter(me.hasCached).count == 2)
        // And so does removing a friend from this phone.
        try await me.sync.removeFriend(chitra.me, now: t)
        await server.fail(nil)
        #expect(dosaFiles.filter(me.hasCached).isEmpty)
        #expect(try await me.store.contents().visits.isEmpty)

        // A picture that isn't this user's to see is never fetched into the cache at all.
        await #expect(throws: SocialError.notFound) { try await me.sync.photo(at: dosaFiles[0]) }
        #expect(!me.hasCached(dosaFiles[0]))
    }

    @Test("Signing out, a session that lapsed, deleting the account and erasing all empty the folder of friends' pictures", arguments: [
        "sign out", "lapsed", "delete account", "erase",
    ])
    func friendsPicturesGoWithTheSession(ending: String) async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let coffee = try await asha.visit(note: "Filter coffee", photo: "a1")
        try await asha.share()
        await server.passTwoHours()
        try await me.sync.pull(now: t)
        let files = try await asha.paths(of: coffee.id)
        for path in files { _ = try await me.sync.photo(at: path) }
        #expect(files.filter(me.hasCached).count == 2)

        switch ending {
        case "sign out":
            // Whether or not the server could be told.
            await server.setOffline(true)
            try await me.sync.signOut(now: t)
            await server.setOffline(false)
        case "lapsed":
            try await me.backend.signOut()
            #expect(try await me.sync.restore(now: t) == nil)
        case "delete account":
            try await me.sync.deleteAccount()
        default:
            try await me.sync.eraseEverything()
        }
        #expect(files.filter(me.hasCached).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: me.cache.directory.path(percentEncoded: false)))
        #expect(try await me.store.contents().isEmpty)
        // Her own phone and her own pictures on the server are untouched.
        #expect(await server.storedPaths() == files.sorted())
        #expect(try await asha.store.shareStatus(of: coffee.id) == .shared)
    }

    // MARK: - Two phones, and changes of mind

    @Test("A visit taken back on one phone stays taken back when another phone edits it before it has heard the whole story")
    func takenBackElsewhere() async throws {
        let server = server()
        let phone = try await Handset.joined("phone", as: "me", on: server), tablet = try await Handset.joined("tablet", as: "me", on: server)
        let asha = try await Handset.joined("asha", on: server)
        let id = Visit.ID.make()
        try await phone.visit(id)
        try await tablet.visit(id)
        try await phone.share()
        try await tablet.sync.pull(now: t)

        // "Only me" on the tablet. The phone reads that while doing something else, and nobody looks at what it read.
        try await tablet.journal.setAudience(.onlyMe, for: id, now: t)
        try await tablet.share()
        try await asha.sync.requestFriend(phone.me, now: t)
        try await phone.sync.acceptFriend(asha.me, now: t)
        #expect(await server.rows(of: phone.me).isEmpty)

        // Another word in the note is not "share it again".
        try await phone.journal.setNote("Filter coffee, two", for: id, now: t + 60)
        #expect(try await phone.sync.note(id, in: phone.journal, now: t + 60) == .notShared)
        #expect(try await phone.share(now: t + 60).confirmed == 0)
        #expect(await server.rows(of: phone.me).isEmpty)
        let visit = try #require(try await phone.journal.visit(id))
        #expect(visit.audience == .onlyMe && visit.isAudienceChosen && visit.note == "Filter coffee, two")
        // The journal knows now, and is told once.
        #expect(try await phone.sync.takeWithdrawals(in: phone.journal, now: t + 60).isEmpty)

        // The user's own switch brings it back.
        try await phone.journal.setAudience(.friends, for: id, now: t + 120)
        #expect(try await phone.share(now: t + 120).confirmed == 1)
        #expect(await server.rows(of: phone.me).map(\.note) == ["Filter coffee, two"])

        // Taken back on the tablet again, while the phone has it deleted with Undo still showing.
        try await tablet.sync.pull(now: t + 120)
        try await tablet.journal.setAudience(.friends, for: id, now: t + 130)
        try await tablet.sync.noteAll(in: tablet.journal, now: t + 130)
        try await tablet.journal.setAudience(.onlyMe, for: id, now: t + 140)
        try await tablet.share(now: t + 140)
        let undo = try await phone.journal.deleteVisit(id, now: t + 150)
        try await phone.sync.refresh(journal: phone.journal, holding: { [id] }, now: t + 150)
        try await phone.journal.undo(undo, now: t + 160)
        #expect(try await phone.share(now: t + 160).confirmed == 0)
        #expect(try await phone.journal.visit(id)?.audience == .onlyMe)
        #expect(await server.rows(of: phone.me).isEmpty)
    }

    @Test("A deleted visit stays with friends while it can still be undone, and keeps its paws if it is")
    func deleteAndUndo() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let coffee = try await me.visit()
        try await me.share()
        await server.passTwoHours()
        try await asha.sync.pull(now: t)
        try await asha.sync.setPaw(true, on: SocialPaths.remoteID(for: coffee.id), now: t)
        try await asha.sync.push(now: t)

        let undo = try await me.journal.deleteVisit(coffee.id, now: t)
        #expect(try await me.sync.noteAll(in: me.journal, holding: { [undo.visitID] }, now: t) == 0)
        try await me.sync.refresh(journal: me.journal, holding: { [undo.visitID] }, now: t)
        try await me.journal.undo(undo, now: t)
        #expect(try await me.share() == SocialSync.PushOutcome())
        try await asha.sync.pull(now: t)
        #expect(try await asha.feedNotes() == ["Filter coffee"])
        #expect(try await me.store.paws(on: coffee.id).map(\.handle) == ["asha_test"])

        // The offer passed: now it goes.
        _ = try await me.journal.deleteVisit(coffee.id, now: t)
        #expect(try await me.sync.noteAll(in: me.journal, now: t) == 1)
        try await me.sync.push(now: t)
        #expect(await server.rows(of: me.me).isEmpty)
    }

    @Test("Signing out doesn't wait for a server that doesn't answer, and still leaves nothing behind", .timeLimit(.minutes(5)))
    func slowSignOut() async throws {
        let server = ScriptedSocial(now: t)
        let me = try await Handset.joined("me", on: server)
        try await me.visit()
        try await me.sync.noteAll(in: me.journal, now: t)
        // Longer than this test may take: waiting for it would be noticed on any Mac.
        await server.setDelay(.seconds(3_600))
        try await me.sync.signOut(now: t, patience: .milliseconds(20))
        #expect(try await me.store.session() == nil)
    }

    // MARK: - A long absence

    @Test("Away longer than the server remembers a deleted visit, the phone reads everything again and drops what is gone")
    func longAbsence() async throws {
        let server = server()
        let me = try await Handset.joined("me", on: server), asha = try await Handset.joined("asha", on: server)
        try await server.befriend(me, asha)
        let coffee = try await asha.visit(note: "Filter coffee", photo: "a1")
        try await asha.visit(on: Fixture.date(16, 14), note: "Idli", photo: "a2")
        try await asha.share()
        await server.passTwoHours()
        #expect(try await me.sync.pull(now: t).visitCount == 2)
        let files = try await asha.paths(of: coffee.id)
        for path in files { _ = try await me.sync.photo(at: path) }

        // She deletes one. This phone is away, and after thirty days the server's housekeeping forgets the tombstone.
        _ = try await asha.journal.deleteVisit(coffee.id, now: t)
        try await asha.share()
        await server.advance(by: 31 * 86_400)
        #expect(await server.purgeExpired() == 1)
        #expect(await server.deletedVisitIDs().isEmpty)

        // No tombstone will ever come, so the phone asks for everything and keeps only what it is given.
        let later = t + 31 * 86_400 + 7_300
        let outcome = try await me.sync.pull(now: later)
        #expect(outcome.tombstoneCount == 0 && outcome.visitCount == 1)
        #expect(try await me.feedNotes() == ["Idli"])
        #expect(files.filter(me.hasCached).isEmpty)
        // And from there on it reads from where it stopped again.
        #expect(try await me.sync.pull(now: later + 60) == SocialSync.PullOutcome(pageCount: 1))
    }

    @Test("Taken back on one phone longer ago than the server remembers, a visit isn't sent again by the other", arguments: [false, true])
    func takenBackLongAgo(isEdited: Bool) async throws {
        let server = server()
        let phone = try await Handset.joined("phone", as: "me", on: server), tablet = try await Handset.joined("tablet", as: "me", on: server)
        let id = Visit.ID.make()
        try await phone.visit(id)
        try await tablet.visit(id)
        try await phone.share()
        try await tablet.sync.refresh(journal: tablet.journal, now: t)
        #expect(try await tablet.store.shareStatus(of: id) == .shared)

        try await phone.journal.setAudience(.onlyMe, for: id, now: t)
        try await phone.share()
        await server.advance(by: 31 * 86_400)
        #expect(await server.purgeExpired() == 1)

        let later = t + 31 * 86_400
        if isEdited {
            try await tablet.journal.setNote("Filter coffee, two", for: id, now: later)
            #expect(try await tablet.sync.note(id, in: tablet.journal, now: later) == .queued)
        }
        let round = try await tablet.sync.refresh(journal: tablet.journal, now: later)
        #expect(round.pull?.withdrawn == [id] && round.push == SocialSync.PushOutcome())
        #expect(await server.rows(of: phone.me).isEmpty)
        #expect(await server.storedPaths().isEmpty)
        #expect(try await tablet.journal.visit(id)?.audience == .onlyMe)
        #expect(try await tablet.store.shareStatus(of: id) == .notShared)
    }
}
