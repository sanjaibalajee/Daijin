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

    private func upload(
        _ number: Int, by id: SocialProfile.ID, at place: PlaceReference = PlaceReference(Spots.kiosk), on date: Date = Fixture.date(16, 13),
        note: String = "Filter coffee", spot: Coordinate? = nil, label: String? = nil, token: String = "abc123def456"
    ) -> VisitUpload {
        let visit = SharedVisit.ID(SocialPaths.uuid(named: "\(id.rawValue).\(number)"))
        return VisitUpload(
            id: visit, place: place, visitedAt: date, note: note,
            photoPath: SocialPaths.photo(user: id, visit: visit, token: token), thumbPath: SocialPaths.thumb(user: id, visit: visit, token: token),
            coordinate: spot, placeLabel: label
        )
    }

    /// Long enough for everything already there to reach friends.
    private static let twoHours: TimeInterval = 7_201

    /// Reports about a person and their visits: how many, and how many still say who made them.
    private func reports(on server: ScriptedSocial, about id: SocialProfile.ID) async -> [Int] {
        let counts = await server.reportCounts(about: id)
        return [counts.all, counts.named]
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
        #expect(try await guest.phone.findProfiles(handlePrefix: "nik").map(\.displayName) == ["Nikhil Das"])
        #expect(try await guest.phone.findProfiles(handlePrefix: "zzz").isEmpty)

        // Twenty-one visits now: the one an hour old waits, and so does the one by someone not yet a friend.
        #expect(page.visits.count == 21 && page.tombstones.isEmpty && !page.hasMore)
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

        // Every sample picture, by the names the app ships them under.
        let pictures = (page.visits + later.visits + backfilled.visits).compactMap(\.photoPath)
        #expect(Set(pictures) == Set([
            "filter-coffee", "masala-dosa", "idli", "cappuccino", "croissant", "biryani", "pizza", "ice-cream", "cake", "burger", "craft-beer",
            "thali", "pasta", "chai",
        ].map { "sample-\($0).jpg" }))
        #expect(pictures.count == 23 && pictures.allSatisfy(SocialPaths.isSample))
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
        let signedIn = try #require(try await asha.phone.session())
        #expect(signedIn.userID == asha.id && signedIn.handle == "asha_test" && signedIn.displayName == "Asha" && signedIn.joinedAt != nil)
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

        // Asking back is accepting, and then each sees the other's once its two hours are up.
        #expect(try await bala.phone.requestFriend(asha.id) == .accepted)
        try await post(upload(1, by: bala.id, note: "Idli"), from: bala)
        #expect(try await everything(bala).visits.map(\.note) == ["Idli"])
        await server.advance(by: Self.twoHours)
        #expect(try await everything(bala).visits.map(\.note) == ["Idli", "Filter coffee"])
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

    @Test("A visit reaches friends two hours after the server first had it and its photo, whatever time the phone gave")
    func twoHours() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let copy = shelf.directory.appending(path: "b.jpg")
        // Last night, her phone says. The server counts from when it was told.
        let fresh = try await post(upload(1, by: asha.id, on: Fixture.now - 20 * 3_600, note: "Last night, I say"), from: asha)
        let early = try await post(upload(2, by: asha.id, on: Fixture.now - 20 * 60, note: "Never seen"), from: asha)

        var page = try await everything(bala)
        #expect(page.visits.isEmpty && page.places.isEmpty)
        // Its owner has it at once, and so does the file.
        let hers = try await everything(asha).visits
        #expect(hers.map(\.note) == ["Last night, I say", "Never seen"])
        #expect(hers.allSatisfy { $0.visibleAt >= Fixture.now + 7_200 && $0.visibleAt < Fixture.now + 7_201 })
        await #expect(throws: SocialError.notFound) { try await bala.phone.fetchPhoto(at: fresh.photoPath, to: copy) }
        // Deleted before anyone could see it: friends never hear of it at all.
        try await asha.phone.push(.visit(early.tombstone))

        await server.advance(by: 7_199)
        #expect(try await everything(bala).visits.isEmpty)
        await server.advance(by: 2)
        page = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(page.visits.map(\.note) == ["Last night, I say"] && page.tombstones.isEmpty && page.places.map(\.reference.name) == ["Kaapi Kiosk"])
        try await bala.phone.fetchPhoto(at: fresh.photoPath, to: copy)

        // Words can change without a wait. Another picture can't: the two hours start again, for the row and for the file.
        var edited = fresh
        edited.note = "Last night, and vada"
        try await asha.phone.push(.visit(edited))
        var next = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(next.visits.map(\.note) == ["Last night, and vada"])
        page = next
        let swapped = try await post(upload(1, by: asha.id, on: Fixture.now - 20 * 3_600, note: "Another picture", token: "zzz999zzz999"), from: asha)
        #expect(swapped.id == fresh.id && swapped.photoPath != fresh.photoPath)
        // Until they are over nothing of it is with friends, not the picture they had either.
        let retaken = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(retaken.visits.isEmpty && retaken.tombstones == [.init(id: swapped.id)])
        for path in [swapped.photoPath, fresh.photoPath] {
            await #expect(throws: SocialError.notFound) { try await bala.phone.fetchPhoto(at: path, to: copy) }
        }
        await server.advance(by: Self.twoHours)
        next = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(next.visits.map(\.photoPath) == [swapped.photoPath])
        page = next
        try await bala.phone.fetchPhoto(at: swapped.photoPath, to: copy)
        // The same name with another file behind it is as new as any other picture.
        try await asha.phone.removePhotos(at: [swapped.photoPath])
        try await asha.phone.uploadPhoto(from: try await shelf.uploads(forPhoto: "q", thumb: "t").photo, to: swapped.photoPath)
        await #expect(throws: SocialError.notFound) { try await bala.phone.fetchPhoto(at: swapped.photoPath, to: copy) }
        await server.advance(by: Self.twoHours)
        // A picture already on the phone is never fetched again, so this one goes to another file.
        let second = copy.appendingPathExtension("again")
        try await bala.phone.fetchPhoto(at: swapped.photoPath, to: second)
        #expect(try Data(contentsOf: second) == Data("photo of q".utf8))

        // Past visits only: a phone whose clock is ahead means now, and nobody means the day after tomorrow.
        try await post(upload(3, by: asha.id, on: await server.now + 3600, note: "A little ahead"), from: asha)
        let ahead = await server.rows(of: asha.id).first { $0.note == "A little ahead" }, now = await server.now
        #expect(ahead.map { $0.visitedAt >= now && $0.visitedAt < now + 1 } == true)
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(upload(4, by: asha.id, on: await server.now + 2 * 86_400))) }
    }

    @Test("A deleted visit is blanked at once, friends hear of it only if they could have seen it, and after thirty days it is gone")
    func tombstones() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let apple = PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5")
        let seen = try await post(upload(1, by: asha.id, at: apple, note: "Seen", spot: Spots.mylapore, label: "My corner"), from: asha)
        await server.advance(by: Self.twoHours)
        let early = try await post(upload(2, by: asha.id, note: "Never seen"), from: asha)
        let page = try await everything(bala)
        #expect(page.visits.map(\.note) == ["Seen"])
        try await bala.phone.push(.reaction(ReactionChange(visitID: seen.id)))

        // Deleted before anyone could see it: friends never hear of it at all.
        try await asha.phone.push(.visit(early.tombstone))
        // Deleted after: a tombstone, once, and the row is no longer readable.
        try await asha.phone.push(.visit(seen.tombstone))
        try await asha.phone.push(.visit(seen.tombstone))
        let after = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(after.visits.isEmpty && after.tombstones == [.init(id: seen.id)] && after.places.isEmpty)
        #expect(try await bala.phone.changes(after: after.nextCursor, limit: 500).tombstones.isEmpty)
        #expect(try await everything(asha).tombstones.map(\.id) == [early.id, seen.id])
        // A tombstone for a visit the server never had does nothing, and neither does someone else's.
        try await asha.phone.push(.visit(upload(9, by: asha.id).tombstone))
        try await bala.phone.push(.visit(seen.tombstone))
        #expect(await server.deletedVisitIDs().count == 2)

        // All that is left of either: whose it was, that it is gone, and when that happened.
        for id in [seen.id, early.id] {
            let left = try #require(await server.deletedRow(id))
            #expect(left.userID == asha.id && left.placeID.rawValue.isEmpty && left.note == nil && left.photoPath == nil && left.thumbPath == nil)
            #expect(left.coordinate == nil && left.placeLabel == nil && left.reactions.isEmpty)
            // Not when the visit was: when it was deleted.
            #expect(left.visitedAt > Fixture.now + 7_200)
        }
        #expect(await server.deletedRow(early.id)?.visibleAt == .distantFuture)

        // The owner's housekeeping, run daily.
        await server.advance(by: 29 * 86_400)
        #expect(await server.purgeExpired() == 0)
        await server.advance(by: 2 * 86_400)
        #expect(await server.purgeExpired() == 2)
        // Once: the next night there is nothing new to do.
        #expect(await server.purgeExpired() == 0)
        // A friend who reads everything hears nothing of it any more. Her own phones always do.
        #expect(try await everything(bala).tombstones.isEmpty)
        #expect(try await everything(asha).tombstones == [.init(id: early.id, revision: 2), .init(id: seen.id, revision: 2)])
        // The places nothing points at any more went with them.
        #expect(await server.storedPlaces().isEmpty)

        // A phone that was away sends it as if nothing had happened, and is told. Chosen again, it goes on from there.
        for old in [nil, 1] {
            await #expect(throws: SocialError.visitChanged) { try await asha.phone.save(seen, revision: old, again: false) }
        }
        #expect(await server.rows(of: asha.id).isEmpty)
        #expect(try await asha.phone.save(seen, revision: nil, again: true) == 3)
        // Old as it is, friends get it after the two hours.
        #expect(try await everything(bala).visits.isEmpty)
        await server.advance(by: Self.twoHours)
        #expect(try await everything(bala).visits.map(\.note) == ["Seen"])
        // The one who has read that it is gone needs no more than the revision.
        #expect(try await asha.phone.save(early, revision: 2, again: false) == 3)
    }

    @Test("A block ends the friendship and hides each from the other")
    func blocks() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala"), chitra = try await join(server, "chitra")
        try await befriend(asha, bala)
        try await befriend(asha, chitra)
        let visit = try await post(upload(1, by: asha.id), from: asha)
        await server.advance(by: Self.twoHours)
        try await chitra.phone.push(.reaction(ReactionChange(visitID: visit.id)))
        #expect(try await everything(bala).visits.count == 1)

        try await bala.phone.block(asha.id)
        try await bala.phone.block(asha.id)
        for (one, other) in [(asha, bala), (bala, asha)] {
            let page = try await everything(one)
            #expect(!page.friendships.contains { $0.userID == other.id } && !page.profiles.contains { $0.id == other.id })
            #expect(try await one.phone.findProfiles(handlePrefix: "\(other.phone.name)_te").isEmpty)
            await #expect(throws: SocialError.notFound) { try await one.phone.requestFriend(other.id) }
            // Whoever was blocked can still say why they think so.
            try await one.phone.report(.profile(other.id, reason: "Unkind"))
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

    @Test("A handle is answered honestly before it is taken, and one given up is held for the one who had it")
    func handles() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        func rename(_ who: Member, _ handle: String) async throws {
            _ = try await who.phone.saveProfile(ProfileDraft(handle: handle, displayName: "Someone"))
        }
        #expect(try await asha.phone.handleStatus("Asha_Test") == .yours)
        #expect(try await asha.phone.handleStatus("bala_test") == .taken)
        #expect(try await asha.phone.handleStatus("support") == .notAllowed)
        #expect(try await asha.phone.handleStatus("ab") == .notAllowed)
        #expect(try await asha.phone.handleStatus(" asha_eats ") == .free)
        try await rename(asha, "asha_eats")
        #expect(try await asha.phone.handleStatus("asha_walks") == .tooSoon)
        // Hers again if she wants it later, nobody else's until ninety days are over.
        #expect(try await bala.phone.handleStatus("asha_test") == .taken)
        await #expect(throws: SocialError.conflict) { try await rename(bala, "asha_test") }
        await server.advance(by: 91 * 86_400)
        #expect(try await bala.phone.handleStatus("asha_test") == .free)
    }

    @Test("A request taken back can be made again, a friend's no cannot, and a picture is for anyone not blocked")
    func askingAgainAndPictures() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        try await asha.phone.removeFriend(bala.id)
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        try await bala.phone.removeFriend(asha.id)
        await #expect(throws: SocialError.askedRecently) { try await asha.phone.requestFriend(bala.id) }

        // Whoever ended a friendship can ask again. The other one can't, if it was them who asked.
        try await befriend(bala, asha)
        try await bala.phone.removeFriend(asha.id)
        #expect(try await bala.phone.requestFriend(asha.id) == .pending)
        try await asha.phone.acceptFriend(bala.id)
        try await asha.phone.removeFriend(bala.id)
        await #expect(throws: SocialError.askedRecently) { try await bala.phone.requestFriend(asha.id) }

        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        let path = SocialPaths.avatar(user: asha.id, token: SocialPaths.randomToken())
        await #expect(throws: SocialError.refused) { try await bala.phone.setAvatar(path) }
        try await asha.phone.uploadPhoto(from: files.thumb, to: path)
        let copy = shelf.directory.appending(path: "copy.jpg")
        await #expect(throws: SocialError.self) { try await bala.phone.fetchPhoto(at: path, to: copy) }
        #expect(try await asha.phone.setAvatar(path).avatarPath == path)
        try await bala.phone.fetchPhoto(at: path, to: copy)
        try await asha.phone.block(bala.id)
        await #expect(throws: SocialError.self) { try await bala.phone.fetchPhoto(at: path, to: copy) }
    }

    @Test("Handles, words, files and reports are checked as the server checks them")
    func refusals() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        func draft(_ handle: String, _ name: String = "Someone") -> ProfileDraft {
            ProfileDraft(handle: handle, displayName: name, adultConfirmedAt: Fixture.now, consentAt: Fixture.now)
        }
        await #expect(throws: SocialError.conflict) { try await bala.phone.saveProfile(draft("Asha_Test")) }
        for handle in ["ab", "has space", "support", "dai_jin", "total_moron", String(repeating: "a", count: 21), "adm1n_bala", "0ff1c1al", "help"] {
            await #expect(throws: SocialError.refused) { try await bala.phone.saveProfile(draft(handle)) }
        }
        for name in ["", " padded ", String(repeating: "n", count: 41), "You idiot", "Daijin Support", "D 4 1 J 1 N · team", "Adm!n Bala", "m.0.r.0.n"] {
            await #expect(throws: SocialError.refused) { try await bala.phone.saveProfile(draft("bala_test", name)) }
        }
        #expect(try await bala.phone.saveProfile(draft("Bala_2", "Bala R")).handle == "bala_2")
        // One change is free, the next waits thirty days, and the name can still change meanwhile.
        await #expect(throws: SocialError.refused) { try await bala.phone.saveProfile(draft("padmini_22")) }
        await server.advance(by: 31 * 86_400)
        #expect(try await bala.phone.saveProfile(draft("padmini_22", "Padmini from the Phelps team")).handle == "padmini_22")

        // Without the two confirmations a name can change, and no profile can be made.
        #expect(try await bala.phone.saveProfile(ProfileDraft(handle: "padmini_22", displayName: "Bala")).displayName == "Bala")
        let newcomer = server.phone("newcomer")
        _ = try await newcomer.signIn(with: .scripted("newcomer"))
        await #expect(throws: SocialError.refused) { try await newcomer.saveProfile(ProfileDraft(handle: "newcomer", displayName: "New")) }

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
        await server.advance(by: Self.twoHours)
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
        await server.advance(by: Self.twoHours)
        try await asha.phone.push(.reaction(ReactionChange(visitID: his.id)))
        // Each reported something of the other's.
        try await bala.phone.report(.visit(hers.id, reason: "Not a place"))
        try await bala.phone.report(.profile(asha.id, reason: "Pretending"))
        try await asha.phone.report(.visit(his.id, reason: "Not a place"))
        #expect(await reports(on: server, about: asha.id) == [2, 2])
        #expect(await reports(on: server, about: bala.id) == [1, 1])
        #expect(await server.storedPlaces().count == 2)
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
        #expect(await server.rows(of: asha.id).isEmpty)
        #expect(await server.deletedVisitIDs().isEmpty)
        // Reports about her went with what they pointed at. The one she made still counts, and no longer says who made it.
        #expect(await reports(on: server, about: asha.id) == [0, 0])
        #expect(await reports(on: server, about: bala.id) == [1, 0])
        // The place only she had a visit at is gone too.
        #expect(await server.storedPlaces().count == 1)

        // A session that outlived the account, or one that never made a profile, can put nothing up.
        let ghost = server.phone("ghost")
        #expect(try await !ghost.signIn(with: .scripted("asha")).hasProfile)
        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        await #expect(throws: SocialError.refused) { try await ghost.uploadPhoto(from: files.photo, to: hers.photoPath) }
        await #expect(throws: SocialError.refused) { try await ghost.push(.visit(hers)) }
        await #expect(throws: SocialError.refused) { try await ghost.requestFriend(bala.id) }
        #expect(await server.storedPaths().allSatisfy { $0.hasPrefix(bala.id.rawValue) })
        #expect(await server.storedPlaces().count == 1)
        // The handle is nobody's for ninety days, not hers either.
        #expect(try await bala.phone.handleStatus("asha_test") == .taken)
        await #expect(throws: SocialError.conflict) { _ = try await join(server, "asha") }
        await server.advance(by: 91 * 86_400)
        #expect(try await join(server, "asha").id == asha.id)
    }

    @Test("A place found again takes the kind and the spot it is sent with, and what one says of oneself isn't shown to a search")
    func placesAndLines() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala"), chitra = try await join(server, "chitra")
        try await befriend(asha, bala)
        try await post(upload(1, by: asha.id), from: asha)
        await server.advance(by: Self.twoHours)
        let page = try await everything(bala)
        var bakery = Spots.kiosk
        bakery.category = .bakery
        bakery.coordinate = Spots.kiosk.coordinate.moved(north: 40)
        try await asha.phone.push(.visit(upload(1, by: asha.id, at: PlaceReference(bakery))))
        #expect(await server.storedPlaces().count == 1)
        // It reaches a friend with the visit there.
        let next = try await bala.phone.changes(after: page.nextCursor, limit: 500)
        #expect(next.places.map(\.reference.category) == ["bakery"] && next.places.first?.reference.coordinate == bakery.coordinate)

        _ = try await asha.phone.saveProfile(ProfileDraft(handle: "asha_test", displayName: "Asha", about: "Coffee first"))
        #expect(try await bala.phone.findProfiles(handlePrefix: "ash").map(\.about) == ["Coffee first"])
        #expect(try await chitra.phone.findProfiles(handlePrefix: "ash").map(\.about) == [""])
        #expect(try await chitra.phone.findProfiles(handlePrefix: "asha_test").map(\.about) == ["Coffee first"])
    }

    @Test("A note taken back after it was read can still be reported, for thirty days, and one never read can't")
    func removedLines() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let read = NoteDraft(readerID: bala.id, spot: TogetherPlace(Spots.kiosk), text: "Hello")
        let sealed = NoteDraft(readerID: bala.id, spot: TogetherPlace(Spots.kiosk), text: "Hello again")
        for note in [read, sealed] { try await asha.phone.send(.leaveNote(note)) }
        await server.advance(by: Self.twoHours)
        #expect(try await bala.phone.openNote(read.id) == "Hello")
        for note in [read, sealed] { try await asha.phone.send(.removeNote(note.id)) }
        #expect(try await bala.phone.together().notes.isEmpty)
        try await bala.phone.report(.note(read.id, reason: "Rude"))
        await #expect(throws: SocialError.notFound) { try await bala.phone.report(.note(sealed.id, reason: "Rude")) }
        #expect(await reports(on: server, about: asha.id) == [1, 1])

        await server.advance(by: 31 * 86_400)
        await server.purgeExpired()
        await #expect(throws: SocialError.notFound) { try await bala.phone.report(.note(read.id, reason: "Rude")) }
        // The report itself waits for the owner.
        #expect(await reports(on: server, about: asha.id) == [1, 1])
    }

    // MARK: - What the privacy review asked for

    @Test("A shared place says nothing of who was there, and nobody can make, rename or move a starter or Apple place")
    func sharedPlaces() async throws {
        let seed = SeedPlace(id: "che_0007", name: "Made-up  Meals", category: .restaurant, coordinate: Spots.mylapore.moved(north: 900), city: .chennai)
        let server = ScriptedSocial(now: Fixture.now, catalogue: SeedCatalogue(places: [seed]), cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala"), chitra = try await join(server, "chitra")
        try await befriend(asha, bala)
        let starter = PlaceReference(provider: .seed, providerPlaceID: "che_0007")
        let apple = PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", city: "chennai")
        let spot = Spots.mylapore.moved(north: 30)

        // A starter place is pointed at. One the server wasn't loaded with doesn't exist, and nothing sent with one is taken.
        var atStarter = upload(1, by: asha.id, at: starter, note: "Meals")
        (atStarter.latitude, atStarter.longitude, atStarter.placeLabel) = (12.9, 77.6, "Somewhere else")
        try await post(atStarter, from: asha)
        await #expect(throws: SocialError.notFound) {
            try await asha.phone.push(.visit(upload(5, by: asha.id, at: PlaceReference(provider: .seed, providerPlaceID: "che_9999"))))
        }
        for forged in [
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Renamed"),
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", coordinate: Spots.garage.coordinate),
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", city: "bengaluru"),
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", category: "bar"),
            PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", name: "My name for everyone"),
            PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", coordinate: Spots.garage.coordinate),
            PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", category: "bar"),
            PlaceReference(provider: .apple, providerPlaceID: " "),
            PlaceReference(provider: .manual, providerPlaceID: nil, name: "No spot"),
            PlaceReference(provider: .manual, providerPlaceID: nil, coordinate: Spots.mylapore),
        ] {
            await #expect(throws: SocialError.refused, "\(forged)") { try await asha.phone.push(.visit(upload(5, by: asha.id, at: forged))) }
        }
        #expect(await server.storedPlaces().map(\.reference) == [
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Made-up Meals", coordinate: seed.coordinate, city: "chennai", category: "restaurant"),
        ])

        // An Apple place is one row per identifier, whoever comes, with a city only if it is one the catalogue has.
        let atApple = try await post(upload(2, by: asha.id, at: apple, note: "Cortado", spot: spot, label: "  My   corner "), from: asha)
        try await post(upload(1, by: chitra.id, at: PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5", city: "mumbai")), from: chitra)
        try await post(upload(2, by: chitra.id, at: PlaceReference(provider: .apple, providerPlaceID: "I9Z8Y7X6", city: "mumbai")), from: chitra)
        #expect(await server.storedPlaces().map(\.reference).filter { $0.provider == .apple }.sorted { ($0.providerPlaceID ?? "") < ($1.providerPlaceID ?? "") } == [
            apple, PlaceReference(provider: .apple, providerPlaceID: "I9Z8Y7X6"),
        ])

        // What is the author's own goes with the visit, at an Apple place and nowhere else.
        let hers = try await everything(asha).visits
        #expect(hers.first { $0.id == atApple.id }?.coordinate == spot && hers.first { $0.id == atApple.id }?.placeLabel == "My corner")
        #expect(hers.first { $0.id == atStarter.id }?.coordinate == nil && hers.first { $0.id == atStarter.id }?.placeLabel == nil)
        var bad = upload(6, by: asha.id, at: apple, spot: spot, label: "what a moron")
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        bad.placeLabel = String(repeating: "x", count: VisitUpload.labelLimit + 1)
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        bad.placeLabel = nil
        bad.longitude = nil
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }
        (bad.latitude, bad.longitude) = (91, 80)
        await #expect(throws: SocialError.refused) { try await asha.phone.push(.visit(bad)) }

        // A friend is sent a place only with a visit they may read; a stranger never.
        #expect(try await everything(bala).places.isEmpty)
        #expect(try await everything(chitra).places.map(\.reference.provider) == [.apple, .apple])
        await server.advance(by: Self.twoHours)
        let page = try await everything(bala)
        #expect(Set(page.places.map(\.reference)) == [
            PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Made-up Meals", coordinate: seed.coordinate, city: "chennai", category: "restaurant"),
            apple,
        ])
        // And a place row has nowhere to say who made it or when.
        for place in page.places {
            #expect(try AmountWords.keys(of: place).isSubset(of: ["id", "provider", "provider_place_id", "name", "lat", "lng", "city", "category"]))
        }
        #expect(Set(Mirror(reflecting: page.places[0]).children.compactMap(\.label)) == ["id", "reference"])
    }

    @Test("Only the cards of people one is connected to are sent, and a search answers by handle")
    func profilesStayPut() async throws {
        let server = ScriptedSocial(now: Fixture.now, cast: .none)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        let chitra = try await join(server, "chitra"), devi = try await join(server, "devi")
        try await befriend(asha, bala)
        try await befriend(bala, chitra)
        #expect(try await chitra.phone.requestFriend(devi.id) == .pending)

        // Mine, a friend's, and a request's either way. Not a friend's friend, not a stranger.
        #expect(try await Set(everything(asha).profiles.map(\.id)) == [asha.id, bala.id])
        #expect(try await Set(everything(chitra).profiles.map(\.id)) == [chitra.id, bala.id, devi.id])
        #expect(try await Set(everything(devi).profiles.map(\.id)) == [devi.id, chitra.id])

        // Someone who gave a paw to a friend's visit is an identifier there and nothing more.
        let his = try await post(upload(1, by: bala.id), from: bala)
        await server.advance(by: Self.twoHours)
        try await chitra.phone.push(.reaction(ReactionChange(visitID: his.id)))
        let page = try await everything(asha)
        #expect(page.visits.first?.reactions.map(\.userID) == [chitra.id] && !page.profiles.contains { $0.id == chitra.id })

        // Anyone else is found by the start of their handle, three letters or more, and gets five things back.
        #expect(try await asha.phone.findProfiles(handlePrefix: "dev").map(\.id) == [devi.id])
        #expect(try await asha.phone.findProfiles(handlePrefix: "de").isEmpty)
        #expect(try await asha.phone.findProfiles(handlePrefix: "").isEmpty)
        #expect(Set(Mirror(reflecting: page.profiles[0]).children.compactMap(\.label)) == ["id", "handle", "displayName", "avatarPath", "about"])
    }

    @Test("Each person has a day's worth of searches, requests, places and reports, and a cap on files")
    func dailyLimits() async throws {
        var limits = ScriptedSocial.Limits()
        (limits.profileSearchesPerDay, limits.friendRequestsPerDay, limits.placeUpsertsPerDay, limits.reportsPerDay, limits.storedObjects) = (2, 2, 3, 2, 3)
        let server = ScriptedSocial(now: Fixture.now, cast: .none, limits: limits)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        let chitra = try await join(server, "chitra"), devi = try await join(server, "devi")

        // Searching. A prefix too short to search for isn't counted.
        #expect(try await asha.phone.findProfiles(handlePrefix: "ba").isEmpty)
        for _ in 0..<2 { #expect(try await asha.phone.findProfiles(handlePrefix: "bal").count == 1) }
        await #expect(throws: SocialError.tooMany) { try await asha.phone.findProfiles(handlePrefix: "bal") }
        #expect(try await bala.phone.findProfiles(handlePrefix: "ash").count == 1)

        // Asking. Asking the same person again, or accepting by asking back, isn't a new request.
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        #expect(try await asha.phone.requestFriend(chitra.id) == .pending)
        await #expect(throws: SocialError.tooMany) { try await asha.phone.requestFriend(devi.id) }
        #expect(try await devi.phone.requestFriend(asha.id) == .pending)
        #expect(try await asha.phone.requestFriend(devi.id) == .accepted)

        // Declined, the same person can't be asked again for a week, though they can ask.
        #expect(try await bala.phone.removeFriend(asha.id))
        await server.advance(by: 86_400)
        await #expect(throws: SocialError.askedRecently) { try await asha.phone.requestFriend(bala.id) }
        await server.advance(by: 6 * 86_400 + 1)
        #expect(try await asha.phone.requestFriend(bala.id) == .pending)
        try await bala.phone.acceptFriend(asha.id)

        // Places: every visit sent names its place. A tombstone names none, so a visit can always be taken back.
        let first = upload(1, by: chitra.id)
        for _ in 0..<3 { try await chitra.phone.push(.visit(first)) }
        await #expect(throws: SocialError.tooMany) { try await chitra.phone.push(.visit(first)) }
        // The same Apple place counts every time, so the limit says nothing about who has been there.
        let apple = upload(1, by: devi.id, at: PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C4D5"))
        for _ in 0..<3 { try await devi.phone.push(.visit(apple)) }
        await #expect(throws: SocialError.tooMany) { try await devi.phone.push(.visit(apple)) }
        try await chitra.phone.push(.visit(first.tombstone))
        #expect(await server.rows(of: chitra.id).isEmpty)

        // Files.
        let files = try await shelf.uploads(forPhoto: "p", thumb: "t")
        for number in 1...3 { try await devi.phone.uploadPhoto(from: files.photo, to: upload(number, by: devi.id).photoPath) }
        await #expect(throws: SocialError.refused) { try await devi.phone.uploadPhoto(from: files.photo, to: upload(4, by: devi.id).photoPath) }
        try await devi.phone.removePhotos(at: [upload(1, by: devi.id).photoPath])
        try await devi.phone.uploadPhoto(from: files.photo, to: upload(4, by: devi.id).photoPath)

        // Reports: each one counts, the same one again too.
        let his = try await post(upload(1, by: bala.id), from: bala)
        await server.advance(by: Self.twoHours)
        for _ in 0..<2 { try await asha.phone.report(.visit(his.id, reason: "Not a place")) }
        await #expect(throws: SocialError.tooMany) { try await asha.phone.report(.profile(bala.id, reason: "Pretending")) }
        #expect(await reports(on: server, about: bala.id) == [1, 1])

        // Tomorrow is another day.
        await server.advance(by: 86_400)
        try await asha.phone.report(.profile(bala.id, reason: "Pretending"))
        #expect(try await asha.phone.findProfiles(handlePrefix: "bal").count == 1)
        // Taken back above, so that it is shared again has to be the user's own word.
        #expect(try await chitra.phone.save(first, revision: nil, again: true) == 3)
        // The owner changes a number without a new version of anything.
        limits.profileSearchesPerDay = 1
        await server.setLimits(limits)
        await #expect(throws: SocialError.tooMany) { try await asha.phone.findProfiles(handlePrefix: "bal") }
    }

    @Test("New visits, paws and what tells others of a plan have a day's worth too, and saying the same again costs nothing")
    func dailyWrites() async throws {
        var limits = ScriptedSocial.Limits()
        (limits.visitsPerDay, limits.reactionsPerDay, limits.planNoticesPerDay) = (1, 1, 1)
        let server = ScriptedSocial(now: Fixture.now, cast: .none, limits: limits)
        let asha = try await join(server, "asha"), bala = try await join(server, "bala")
        try await befriend(asha, bala)
        let first = try await post(upload(1, by: asha.id), from: asha)
        try await asha.phone.push(.visit(first))
        await #expect(throws: SocialError.tooMany) { try await asha.phone.push(.visit(upload(2, by: asha.id))) }
        await server.advance(by: Self.twoHours)
        for _ in 0..<2 { try await bala.phone.push(.reaction(ReactionChange(visitID: first.id))) }
        await #expect(throws: SocialError.tooMany) { try await bala.phone.push(.reaction(ReactionChange(visitID: first.id, kind: .want))) }
        // Taking one back always goes.
        try await bala.phone.push(.reaction(ReactionChange(visitID: first.id, isRemoved: true)))

        let plan = PlanDraft(startsAt: Fixture.now + 2 * 86_400, options: [.init(spot: TogetherPlace(Spots.kiosk))], people: [bala.id])
        try await asha.phone.send(.savePlan(plan))
        for _ in 0..<2 { try await bala.phone.send(.answerPlan(plan.id, .in, votes: [])) }
        await #expect(throws: SocialError.tooMany) { try await bala.phone.send(.answerPlan(plan.id, .out, votes: [])) }
    }

    @Test("Reserved and listed words are found through digits, signs, separators and capitals, and ordinary names are let through", arguments: [
        // As `rules_test.sql` has them.
        ("m0der4t0r_x", "handle", true), ("staff", "handle", true), ("x_5t4ff_x", "handle", true), ("he1p", "handle", true),
        ("h_e_l_p", "handle", true), ("root", "handle", true), ("Verified Vani", "name", true), ("Help Desk", "name", true),
        ("0wner of an 1d10t", "text", true), ("mo-ron", "text", true), ("padmini_admin", "handle", true),
        ("Padmini from Support", "name", true), ("SYSTEM", "handle", true), ("padmin", "handle", true),
        ("D 4 1 J 1 N · team", "name", true), ("Adm!n Ana", "name", true), ("m.0.r.0.n", "name", true), ("dai_jin", "handle", true),
        ("phelps_fan", "handle", false), ("roots_n_shoots", "handle", false), ("Helpful Hema", "name", false),
        ("Owner of a cafe", "name", false), ("the staff were kind", "text", false), ("official opening, with the team", "text", false),
        ("Masala dosa", "text", false), ("padmini_22", "handle", false), ("Padmini R", "name", false), ("Badminton Bala", "name", false),
    ])
    func words(text: String, usage: String, refused: Bool) {
        let kind: ScriptedSocial.Usage = usage == "handle" ? .handle : usage == "name" ? .name : .text
        #expect(ScriptedSocial.hasBannedWord(text, kind) == refused)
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
