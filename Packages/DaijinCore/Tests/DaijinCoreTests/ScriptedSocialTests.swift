import Foundation
import Testing
@testable import DaijinCore

@Suite("The pretend server keeps the real one's rules (made-up people only)")
struct ScriptedSocialTests {
    private typealias Member = (phone: ScriptedSocial.Phone, id: SocialProfile.ID)

    private let shelf = PhotoShelf()

    private func join(_ server: ScriptedSocial, _ name: String) async throws -> Member {
        let phone = server.phone(name)
        let session = try await phone.signIn(with: .scripted(name))
        _ = try await phone.saveProfile(ProfileDraft(handle: "\(name)_test", displayName: name.capitalized, adultConfirmedAt: Fixture.now, consentAt: Fixture.now))
        return (phone, session.userID)
    }

    private func upload(_ number: Int, by id: SocialProfile.ID, at place: Place = Spots.kiosk, on date: Date = Fixture.date(16, 13), note: String = "Filter coffee") -> VisitUpload {
        let visit = SharedVisit.ID(SocialPaths.uuid(named: "\(id.rawValue).\(number)"))
        return VisitUpload(
            id: visit, place: PlaceReference(place), visitedAt: date, note: note,
            photoPath: SocialPaths.photo(user: id, visit: visit, token: "abc123def456"), thumbPath: SocialPaths.thumb(user: id, visit: visit, token: "abc123def456")
        )
    }

    /// Photo, thumbnail, then the row, as the outbox does.
    @discardableResult
    private func post(_ upload: VisitUpload, from member: Member) async throws -> VisitUpload {
        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        try await member.phone.uploadPhoto(from: files.photo, to: upload.photoPath)
        try await member.phone.uploadPhoto(from: files.thumb, to: upload.thumbPath)
        try await member.phone.push(.visit(upload))
        return upload
    }

    private func befriend(_ one: Member, _ other: Member) async throws {
        #expect(try await one.phone.requestFriend(other.id) == .pending)
        try await other.phone.acceptFriend(one.id)
    }

    private func everything(_ member: Member) async throws -> SocialChanges {
        try await member.phone.changes(after: nil, limit: 500)
    }

    // MARK: - The pretend people

    @Test("The same date gives the same pretend friends, with friendships in every state")
    func sampleCast() async throws {
        let one = ScriptedSocial(now: Fixture.now), two = ScriptedSocial(now: Fixture.now)
        let guest = try await join(one, "guest"), twin = try await join(two, "guest")
        let page = try await everything(guest)
        #expect(try await everything(twin) == page)

        let people = Dictionary(uniqueKeysWithValues: page.profiles.map { ($0.id, $0.handle) })
        func handles(_ status: Friendship.Status, byMe: Bool? = nil) -> Set<String> {
            Set(page.friendships.filter { $0.status == status && (byMe == nil || $0.isRequestedByMe == byMe) }.compactMap { people[$0.userID] })
        }
        #expect(handles(.accepted) == ["asha", "kabir", "meera_eats"])
        #expect(handles(.pending, byMe: false) == ["rohan_k"] && handles(.pending, byMe: true) == ["tara"])
        // Strangers are found by handle and nowhere else.
        #expect(Set(people.values) == ["guest_test", "asha", "kabir", "meera_eats", "rohan_k", "tara"])
        #expect(try await guest.phone.findProfiles(handlePrefix: "ni").map(\.displayName) == ["Nikhil Das"])
        #expect(try await guest.phone.findProfiles(handlePrefix: "z").isEmpty)

        // Twelve visits now: the one an hour old waits, and so does the one by someone not yet a friend.
        #expect(page.visits.count == 12 && page.tombstones.isEmpty && !page.hasMore)
        #expect(page.visits.allSatisfy { $0.visibleAt <= Fixture.now && $0.visibleAt == $0.visitedAt + 7200 })
        #expect(Set(page.visits.map(\.userID)).count == 3 && page.places.count == Set(page.visits.map(\.placeID)).count)
        #expect(page.places.allSatisfy { $0.reference.provider == .manual })
        let coffee = try #require(page.visits.first { $0.note == "Filter coffee" })
        #expect(coffee.reactions.compactMap { people[$0.userID] } == ["kabir"])
        #expect(page.visits.first { $0.note == "Chicken biryani" }?.reactions.count == 2)

        await one.advance(by: 3601)
        let later = try await guest.phone.changes(after: page.nextCursor, limit: 500)
        #expect(later.visits.map(\.note) == ["Cappuccino"])
        try await guest.phone.acceptFriend(ScriptedSocial.userID(for: "scripted.rohan_k"))
        let backfilled = try await guest.phone.changes(after: later.nextCursor, limit: 500)
        #expect(backfilled.visits.map(\.note) == ["Idli"])

        // One sample picture each, by the names the app ships them under.
        let pictures = (page.visits + later.visits + backfilled.visits).compactMap(\.photoPath)
        #expect(Set(pictures) == Set([
            "filter-coffee", "masala-dosa", "idli", "cappuccino", "croissant", "biryani", "pizza", "ice-cream", "cake", "burger", "craft-beer",
            "thali", "pasta", "chai",
        ].map { "sample-\($0).jpg" }))
        #expect(pictures.count == 14 && pictures.allSatisfy(SocialPaths.isSample))
        await #expect(throws: SocialError.notFound) { try await guest.phone.fetchPhoto(at: pictures[0], to: shelf.directory.appending(path: "x.jpg")) }
    }

    @Test("With a catalogue, some pretend visits are at starter places")
    func sampleCastAtStarterPlaces() async throws {
        let catalogue = SeedCatalogue(places: [
            SeedPlace(id: "che_0001", name: "Made-up Bakehouse", category: .bakery, coordinate: Spots.mylapore, city: .chennai, score: 5),
            SeedPlace(id: "che_0002", name: "Made-up Tiffin Hall", category: .restaurant, coordinate: Spots.mylapore.moved(north: 400), city: .chennai, score: 4),
            SeedPlace(id: "che_0003", name: "Made-up Meals", category: .restaurant, coordinate: Spots.mylapore.moved(north: 800), city: .chennai, score: 9),
        ])
        let server = ScriptedSocial(now: Fixture.now, catalogue: catalogue)
        let page = try await everything(try await join(server, "guest"))
        let starters = page.places.filter { $0.reference.provider == .seed }
        // Best known first, each kind in turn; a kind the catalogue lacks falls back to a restaurant.
        #expect(Set(starters.compactMap(\.reference.providerPlaceID)) == ["che_0001", "che_0002", "che_0003"])
        #expect(starters.allSatisfy { $0.reference.city == "chennai" } && page.places.contains { $0.reference.provider == .manual })
        let twin = ScriptedSocial(now: Fixture.now, catalogue: catalogue)
        #expect(try await everything(try await join(twin, "guest")) == page)
    }

    // MARK: - Rules

    @Test("Nothing without a session, nothing for a pending request, and friendships are mutual")
    func sessionsAndFriendships() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        await #expect(throws: SocialError.signedOut) { try await server.changes(after: nil, limit: 10) }
        await #expect(throws: SocialError.signedOut) { try await server.findProfiles(handlePrefix: "as") }
        #expect(try await server.session() == nil)

        // Signed in but no profile yet: the session is there, and nothing can be written.
        let newcomer = server.phone("newcomer")
        let session = try await newcomer.signIn(with: .scripted("newcomer"))
        #expect(!session.hasProfile && session.userID == ScriptedSocial.userID(for: "scripted.newcomer"))
        await #expect(throws: SocialError.refused) { try await newcomer.push(.visit(upload(1, by: session.userID))) }

        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        #expect(try await asha.phone.session() == SocialSession(userID: asha.id, handle: "asha_test", displayName: "Asha"))
        let visit = try await post(upload(1, by: asha.id), from: asha)

        // Asked, not answered: neither sees anything of the other, and only the one asked can accept.
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        #expect(try await everything(bala).visits.isEmpty)
        let asked = try #require(try await everything(asha).friendships.first)
        #expect(asked.isRequestedByMe && asked.status == .pending && asked.acceptedAt == nil)
        #expect(try await everything(bala).friendships == [Friendship(userID: asha.id, status: .pending, isRequestedByMe: false, createdAt: asked.createdAt)])
        await #expect(throws: SocialError.notFound) { try await asha.phone.acceptFriend(bala.id) }
        await #expect(throws: SocialError.notFound) { try await bala.phone.fetchPhoto(at: visit.photoPath, to: shelf.directory.appending(path: "a.jpg")) }
        await #expect(throws: SocialError.notFound) { try await bala.phone.push(.reaction(ReactionChange(visitID: visit.id))) }
        await #expect(throws: SocialError.refused) { try await asha.phone.requestFriend(asha.id) }

        // Asking back is accepting, and then each sees the other's.
        #expect(try await bala.phone.requestFriend(asha.id) == .accepted)
        try await post(upload(1, by: bala.id, note: "Idli"), from: bala)
        #expect(try await everything(bala).visits.map(\.note) == ["Filter coffee", "Idli"])
        #expect(try await everything(asha).visits.map(\.note) == ["Filter coffee", "Idli"])
        let copy = shelf.directory.appending(path: "copy.jpg")
        try await bala.phone.fetchPhoto(at: visit.thumbPath, to: copy)
        #expect(try Data(contentsOf: copy) == Data("thumb of t".utf8))

        // Either can end it, and the paws they gave each other go with it.
        try await bala.phone.push(.reaction(ReactionChange(visitID: visit.id)))
        try await bala.phone.push(.reaction(ReactionChange(visitID: visit.id)))
        #expect(try await everything(asha).visits.first { $0.id == visit.id }?.reactions.map(\.userID) == [bala.id])
        #expect(try await asha.phone.removeFriend(bala.id))
        #expect(try await !asha.phone.removeFriend(bala.id))
        #expect(try await everything(asha).visits.map(\.reactions) == [[]])
        #expect(try await everything(bala).visits.map(\.note) == ["Idli"])
        #expect(try await everything(bala).friendships.isEmpty)
    }

    @Test("A visit reaches friends two hours after it started, and a tombstone only if they could have seen it")
    func twoHours() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let fresh = try await post(upload(1, by: asha.id, on: Fixture.now - 30 * 60, note: "Just now"), from: asha)
        let early = try await post(upload(2, by: asha.id, on: Fixture.now - 20 * 60, note: "Never seen"), from: asha)

        var page = try await everything(bala)
        #expect(page.visits.isEmpty && page.places.isEmpty)
        // Its owner has it at once, and so does the file.
        #expect(try await everything(asha).visits.map(\.note) == ["Just now", "Never seen"])
        await #expect(throws: SocialError.notFound) { try await bala.phone.fetchPhoto(at: fresh.photoPath, to: shelf.directory.appending(path: "b.jpg")) }
        // Deleted before anyone could see it: friends never hear of it at all.
        try await asha.phone.push(.visit(early.tombstone))

        await server.advance(by: 90 * 60 - 1)
        #expect(try await everything(bala).visits.isEmpty)
        await server.advance(by: 2)
        page = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(page.visits.map(\.note) == ["Just now"] && page.tombstones.isEmpty && page.places.map(\.reference.name) == ["Kaapi Kiosk"])

        // Deleted after: a tombstone, once, and the row is no longer readable.
        try await asha.phone.push(.visit(fresh.tombstone))
        try await asha.phone.push(.visit(fresh.tombstone))
        let after = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(after.visits.isEmpty && after.tombstones == [.init(id: fresh.id)])
        #expect(try await bala.phone.changes(after: after.nextCursor, limit: 500).tombstones.isEmpty)
        #expect(try await everything(asha).tombstones.map(\.id) == [early.id, fresh.id])
        // A tombstone for a visit the server never had does nothing.
        try await asha.phone.push(.visit(upload(9, by: asha.id).tombstone))
        #expect(await server.deletedVisitIDs().count == 2)

        // Past visits only.
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(upload(3, by: asha.id, on: await server.now + 3600))) }
    }

    @Test("A block ends the friendship and hides each from the other")
    func blocks() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala"), chitra = try await join(server, "chitra")
        try await befriend(asha, bala)
        try await befriend(asha, chitra)
        let visit = try await post(upload(1, by: asha.id), from: asha)
        try await chitra.phone.push(.reaction(ReactionChange(visitID: visit.id)))
        #expect(try await everything(bala).visits.count == 1)

        try await bala.phone.block(asha.id)
        try await bala.phone.block(asha.id)
        for (one, other) in [(asha, bala), (bala, asha)] {
            let page = try await everything(one)
            #expect(!page.friendships.contains { $0.userID == other.id } && !page.profiles.contains { $0.id == other.id })
            #expect(try await one.phone.findProfiles(handlePrefix: "\(other.phone.name)_te").isEmpty)
            await #expect(throws: SocialError.notFound) { try await one.phone.requestFriend(other.id) }
            await #expect(throws: SocialError.notFound) { try await one.phone.report(.profile(other.id, reason: "Unkind")) }
        }
        #expect(try await everything(bala).visits.isEmpty)
        #expect(try await everything(asha).visits.first?.reactions.map(\.userID) == [chitra.id])
        // Only the one who blocked has a list, and can undo it. Being friends again takes a new request.
        #expect(try await bala.phone.blockedProfiles().map(\.handle) == ["asha_test"])
        #expect(try await asha.phone.blockedProfiles().isEmpty)
        try await bala.phone.unblock(asha.id)
        #expect(try await asha.phone.findProfiles(handlePrefix: "bala").map(\.id) == [bala.id])
        #expect(try await everything(bala).visits.isEmpty)
        try await befriend(bala, asha)
        #expect(try await everything(bala).visits.count == 1)
    }

    @Test("Handles, words, files and reports are checked as the server checks them")
    func refusals() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        func draft(_ handle: String, _ name: String = "Someone") -> ProfileDraft {
            ProfileDraft(handle: handle, displayName: name, adultConfirmedAt: Fixture.now, consentAt: Fixture.now)
        }
        await #expect(throws: SocialError.conflict) { try await bala.phone.saveProfile(draft("Asha_Test")) }
        for handle in ["ab", "has space", "support", "dai_jin", "total_moron", String(repeating: "a", count: 21)] {
            await #expect(throws: SocialError.refused) { try await bala.phone.saveProfile(draft(handle)) }
        }
        for name in ["", " padded ", String(repeating: "n", count: 41), "You idiot"] {
            await #expect(throws: SocialError.refused) { try await bala.phone.saveProfile(draft("bala_test", name)) }
        }
        #expect(try await bala.phone.saveProfile(draft("Bala_2", "Bala R")).handle == "bala_2")

        // Files: only in your own folder, only the three shapes, at most 1 MB, never replaced.
        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        let good = upload(1, by: asha.id)
        await #expect(throws: SocialError.refused) { try await bala.phone.uploadPhoto(from: files.photo, to: good.photoPath) }
        await #expect(throws: SocialError.refused) { try await asha.phone.uploadPhoto(from: files.photo, to: "\(asha.id.rawValue)/notes.txt") }
        let big = shelf.directory.appending(path: "big.jpg")
        try Data(count: SocialPaths.photoByteLimit + 1).write(to: big)
        await #expect(throws: SocialError.refused) { try await asha.phone.uploadPhoto(from: big, to: good.photoPath) }
        try await asha.phone.uploadPhoto(from: files.photo, to: good.photoPath)
        await #expect(throws: SocialError.conflict) { try await asha.phone.uploadPhoto(from: files.thumb, to: good.photoPath) }
        try await asha.phone.uploadPhoto(from: files.photo, to: "\(asha.id.rawValue)/avatar-abc123.jpg")
        await #expect(throws: SocialError.refused) { try await bala.phone.removePhotos(at: [good.photoPath]) }
        #expect(await server.storedPaths().count == 2)

        // Rows: your own, with paths of that very visit, a note that fits and is allowed.
        var bad = good
        bad.photoPath = upload(2, by: asha.id).photoPath
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        bad = good
        bad.note = String(repeating: "x", count: 281)
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        bad.note = "what a moron"
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        try await asha.phone.push(.visit(good))
        await #expect(throws: SocialError.refused) { try await bala.phone.push(.visit(good)) }
        #expect(await server.rows(of: asha.id).count == 1)

        // Reports: something you can see, not yourself, counted once; three people hide a visit.
        try await befriend(asha, bala)
        let chitra = try await join(server, "chitra"), devi = try await join(server, "devi")
        try await befriend(asha, chitra)
        try await befriend(asha, devi)
        await #expect(throws: SocialError.refused) { try await asha.phone.report(.visit(good.id, reason: "Mine")) }
        await #expect(throws: SocialError.refused) { try await bala.phone.report(.visit(good.id, reason: "  ")) }
        await #expect(throws: SocialError.notFound) { try await bala.phone.report(.visit(upload(5, by: asha.id).id, reason: "Not there")) }
        let before = try await everything(devi)
        for reporter in [bala, bala, chitra] { try await reporter.phone.report(.visit(good.id, reason: "Not a place")) }
        #expect(try await everything(devi).visits.count == 1)
        try await devi.phone.report(.visit(good.id, reason: "Not a place"))
        let after = try await devi.phone.changes(after: before.nextCursor, limit: 500)
        #expect(after.visits.isEmpty && after.tombstones == [.init(id: good.id)])
        // Its owner still has it, marked.
        #expect(try await everything(asha).visits.map(\.isHidden) == [true])

        try await asha.phone.registerPushToken(PushRegistration(deviceID: "device-0001", token: Data(repeating: 7, count: 32), environment: .sandbox))
        await #expect(throws: SocialError.refused) { try await asha.phone.registerPushToken(PushRegistration(deviceID: "x", token: "zz", environment: .sandbox)) }
    }

    @Test("Deleting an account removes everything of that person at once")
    func accountDeletion() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let hers = try await post(upload(1, by: asha.id), from: asha)
        let his = try await post(upload(1, by: bala.id, note: "Idli"), from: bala)
        try await asha.phone.push(.reaction(ReactionChange(visitID: his.id)))
        let tablet = server.phone("asha-tablet")
        _ = try await tablet.signIn(with: .scripted("asha"))

        try await asha.phone.deleteAccount()
        #expect(try await asha.phone.session() == nil)
        #expect(try await tablet.session() == nil)
        await #expect(throws: SocialError.signedOut) { try await tablet.changes(after: nil, limit: 10) }
        let page = try await everything(bala)
        #expect(page.friendships.isEmpty && page.profiles.map(\.id) == [bala.id])
        #expect(page.visits.map(\.id) == [his.id] && page.visits[0].reactions.isEmpty)
        #expect(await server.storedPaths().allSatisfy { $0.hasPrefix(bala.id.rawValue) })
        #expect(await !server.storedPaths().contains(hers.photoPath))
        // The handle is free again.
        #expect(try await join(server, "asha").id == asha.id)
    }

    // MARK: - Script

    @Test("Offline, refusing the next calls, losing answers and delays can all be scripted")
    func scriptedFailures() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none, delay: .milliseconds(1))
        let asha = try await join(server, "asha")
        await server.forgetCalls()

        await server.setOffline(true)
        await #expect(throws: SocialError.offline) { try await everything(asha) }
        // Who is signed in is known without the network.
        #expect(try await asha.phone.session()?.userID == asha.id)
        await server.setOffline(false)

        await server.refuse(next: 2)
        await #expect(throws: SocialError.refused) { try await everything(asha) }
        await #expect(throws: SocialError.refused) { try await asha.phone.findProfiles(handlePrefix: "as") }
        #expect(try await everything(asha).profiles.count == 1)
        await server.refuse(next: 1, with: .signedOut)
        await #expect(throws: SocialError.signedOut) { try await everything(asha) }

        // The change is made and the answer lost, as when a connection drops.
        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        let visit = upload(1, by: asha.id)
        await server.loseReplies(next: 2)
        await #expect(throws: SocialError.offline) { try await asha.phone.uploadPhoto(from: files.photo, to: visit.photoPath) }
        await #expect(throws: SocialError.offline) { try await asha.phone.push(.visit(visit)) }
        #expect(await server.storedPaths() == [visit.photoPath])
        #expect(await server.rows(of: asha.id).map(\.id) == [visit.id])

        await server.fail { call, _ in call == .push(visit.id) ? .conflict : nil }
        await #expect(throws: SocialError.conflict) { try await asha.phone.push(.visit(visit)) }
        await server.fail(nil)
        try await asha.phone.push(.visit(visit))
        #expect(await server.calls == [
            .changes, .changes, .findProfiles, .changes, .changes, .upload(visit.photoPath), .push(visit.id), .push(visit.id), .push(visit.id),
        ])

        // With the real server's two seconds, a change waits for the read after next.
        let slow = ScriptedSocial(now: Fixture.now, cast: .none, settle: 2)
        let bala = try await join(slow, "bala")
        try await post(upload(1, by: bala.id), from: bala)
        let first = try await everything(bala)
        #expect(first.visits.isEmpty && first.nextCursor == nil && !first.hasMore)
        await slow.advance(by: 3)
        #expect(try await bala.phone.changes(after: first.nextCursor, limit: 500).visits.count == 1)
    }
}
