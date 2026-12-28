import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("What leaves the phone for friends (made-up people and places only)")
struct SocialWireTests {
    private let asha = SocialProfile(id: .init(SocialPaths.uuid(named: "asha")), handle: "asha_t", displayName: "Asha", avatarPath: nil)
    private let visitID = SharedVisit.ID(SocialPaths.uuid(named: "visit"))

    private var upload: VisitUpload {
        VisitUpload(
            id: visitID, place: PlaceReference(Spots.kiosk), visitedAt: Fixture.date(15, 13), note: "Filter coffee",
            photoPath: SocialPaths.photo(user: asha.id, visit: visitID, token: "abc123def456"),
            thumbPath: SocialPaths.thumb(user: asha.id, visit: visitID, token: "abc123def456")
        )
    }

    private var shared: SharedVisit {
        SharedVisit(
            id: visitID, userID: asha.id, placeID: .init(SocialPaths.uuid(named: "place")), visitedAt: Fixture.date(15, 13),
            visibleAt: Fixture.date(15, 15), note: "Filter coffee", photoPath: upload.photoPath, thumbPath: upload.thumbPath,
            updatedAt: Fixture.date(15, 14), reactions: [Reaction(userID: asha.id, createdAt: Fixture.date(15, 16))]
        )
    }

    // MARK: - No money, no bank, no ledger

    /// Plans, notes, replies and favourites, and each change to them.
    private func together(at place: SharedPlace) -> [(String, any Encodable)] {
        let spot = TogetherPlace(
            place: SharedPlace(id: place.id, reference: PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C")), label: "My corner", photoSpot: Spots.mylapore
        )
        let options = [SharedPlan.Option(spot: spot), SharedPlan.Option(spot: TogetherPlace(Spots.kiosk))]
        let plan = SharedPlan(
            id: .init("p"), ownerID: asha.id, startsAt: Fixture.now, status: .settled, settledOptionID: options[0].id, updatedAt: Fixture.now, options: options,
            people: [.init(profile: asha, answer: .in, votes: [options[0].id], askedAt: Fixture.now, answeredAt: Fixture.now)],
            lines: [PlanLine(id: .init("l"), authorID: asha.id, text: "Running late", at: Fixture.now)]
        )
        var again = PlanDraft(plan)
        again.again = [asha.id]
        let note = LeftNote(id: .init("n"), author: asha, reader: asha, spot: spot, text: "Hello", createdAt: Fixture.now, openedAt: Fixture.now, thankedAt: Fixture.now)
        let reply = VisitReply(id: .init("r"), visitID: visitID, guestID: asha.id, senderID: asha.id, text: "Hello", createdAt: Fixture.now)
        let changes: [TogetherChange] = [
            .savePlan(PlanDraft(plan)), .answerPlan(plan.id, .in, votes: [options[0].id]), .settlePlan(plan.id, options[0].id), .cancelPlan(plan.id), .leavePlan(plan.id),
            .savePlan(again), .sayInPlan(PlanLineDraft(planID: plan.id, text: "Running late")), .removePlanLine(plan.lines[0].id),
            .leaveNote(NoteDraft(readerID: asha.id, spot: spot, text: "Hello")), .openNote(note.id), .thankNote(note.id), .removeNote(note.id),
            .sendReply(ReplyDraft(visitID: visitID, guestID: asha.id, text: "Hello")), .removeReply(reply.id), .setFavourites([spot]),
        ]
        return [
            ("together", Together(plans: [plan], notes: [note], replies: [reply], favourites: [Favourite(userID: asha.id, position: 0, spot: spot)], plansWithBlocked: [plan.id], serverTime: Fixture.now)),
            ("report of a note", SocialReport.note(note.id, reason: "Rude")), ("report of a reply", SocialReport.reply(reply.id, reason: "Rude")),
            ("report of a line", SocialReport.planLine(plan.lines[0].id, reason: "Rude")),
        ] + changes.enumerated().map { ("change \($0.offset)", $0.element) }
    }

    @Test("What together() answers is the same after being written down and read back")
    func togetherRoundTrip() throws {
        for (name, value) in together(at: SharedPlace(id: shared.placeID, reference: PlaceReference(Spots.kiosk))) {
            if let value = value as? Together { #expect(try JSONDecoder().decode(Together.self, from: JSONEncoder().encode(value)) == value) }
            if let value = value as? TogetherChange { #expect(try JSONDecoder().decode(TogetherChange.self, from: JSONEncoder().encode(value)) == value, "\(name)") }
        }
    }

    @Test("An answer this phone kept from before it was told of blocked people in plans is still read")
    func olderAnswer() throws {
        let answer = try JSONDecoder().decode(Together.self, from: Data(#"{"plans": [], "notes": [], "replies": [], "favourites": [], "server_time": 0}"#.utf8))
        #expect(answer.plansWithBlocked.isEmpty)
    }

    @Test("What a server or a phone from before wrote is read: no revision, no lines, no agreement, nobody asked again")
    func olderShapes() throws {
        func without(_ keys: Set<String>, _ value: some Encodable) throws -> Data {
            var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            #expect(keys.isSubset(of: object.keys))
            for key in keys { object[key] = nil }
            return try JSONSerialization.data(withJSONObject: object)
        }
        let decoder = JSONDecoder()
        var visit = shared
        visit.revision = 4
        #expect(try decoder.decode(SharedVisit.self, from: without(["revision"], visit)) == shared)
        let gone = SocialChanges.Tombstone(id: visitID, revision: 4)
        #expect(try decoder.decode(SocialChanges.Tombstone.self, from: without(["revision"], gone)) == .init(id: visitID))
        let session = try decoder.decode(SocialSession.self, from: without(["consent_version"], SocialSession(userID: asha.id, handle: "asha_t", consentVersion: 1)))
        #expect(session.consentVersion == nil && !session.needsAgreement)

        let option = SharedPlan.Option(spot: TogetherPlace(Spots.kiosk))
        let line = PlanLine(id: .init("l"), authorID: asha.id, text: "Running late", at: Fixture.now)
        let plan = SharedPlan(id: .init("p"), ownerID: asha.id, startsAt: Fixture.now, updatedAt: Fixture.now, options: [option], people: [], lines: [line])
        #expect(try decoder.decode(SharedPlan.self, from: without(["lines"], plan)).lines.isEmpty)
        var draft = PlanDraft(startsAt: Fixture.now, options: [option], people: [asha.id])
        let plain = draft
        draft.again = [asha.id]
        #expect(try decoder.decode(PlanDraft.self, from: without(["again"], draft)) == plain)
    }

    @Test("Text is counted as Postgres counts it, and only an editor shortens it, by whole letters")
    func serverText() {
        #expect(ServerText.length("🇮🇳") == 2 && ServerText.length("cafe\u{301}") == 5 && ServerText.length("காபி") == 4)
        #expect(ServerText.fits(String(repeating: "🇮🇳", count: 20), SocialProfile.nameLimit) && !ServerText.fits(String(repeating: "🇮🇳", count: 21), SocialProfile.nameLimit))
        #expect(ServerText.shortened("Idli 🇮🇳🇮🇳", to: 8) == "Idli 🇮🇳")
        #expect(ServerText.shortened("Idli", to: 4) == "Idli" && ServerText.shortened("Idli", to: 0).isEmpty)
    }

    @Test("A path tells the user's own phones which of the journal's photos the server has, and nobody the photo's name")
    func photoMarks() {
        let token = SocialPaths.token(forPhoto: "IMG-7.heic"), photo = SocialPaths.photo(user: asha.id, visit: visitID, token: token)
        #expect(SocialPaths.mark(inPath: photo) == SocialPaths.mark(ofPhoto: "IMG-7.heic") && SocialPaths.mark(inPath: photo) != SocialPaths.mark(ofPhoto: "IMG-8.heic"))
        #expect(SocialPaths.mark(inPath: SocialPaths.thumb(user: asha.id, visit: visitID, token: token)) == SocialPaths.mark(inPath: photo))
        #expect(SocialPaths.isPhotoPath(photo, user: asha.id, visit: visitID, thumb: false) && !photo.contains("IMG"))
        #expect(token != SocialPaths.token(forPhoto: "IMG-7.heic"))
        // From before there were marks.
        #expect(SocialPaths.mark(inPath: SocialPaths.photo(user: asha.id, visit: visitID, token: SocialPaths.randomToken())) == nil)
        #expect(SocialPaths.mark(inPath: "\(asha.id.rawValue)/avatar-abc123.jpg") == nil)
    }

    @Test("No type that leaves the phone has a key for an amount, an account, a card, a shop's bank name, an email or a ledger entry")
    func wireKeys() throws {
        let place = SharedPlace(id: shared.placeID, reference: PlaceReference(Spots.kiosk))
        let friendship = Friendship(userID: asha.id, status: .accepted, isRequestedByMe: true, createdAt: Fixture.date(1), acceptedAt: Fixture.date(2))
        var seen: Set<String> = []
        let everything: [(String, any Encodable)] = [
            ("profile", asha),
            ("profile with a picture", SocialProfile(id: asha.id, handle: "asha_t", displayName: "Asha", avatarPath: "\(asha.id.rawValue)/avatar-abc123.jpg")),
            ("draft", ProfileDraft(handle: "asha_t", displayName: "Asha", adultConfirmedAt: Fixture.now, consentAt: Fixture.now)),
            ("session", SocialSession(userID: asha.id, handle: "asha_t", displayName: "Asha", consentVersion: 1)),
            ("credential", AppleCredential(identityToken: "token", nonce: "nonce", authorizationCode: "code")),
            ("friendship", friendship),
            ("place reference", PlaceReference(Spots.kiosk)),
            ("seed reference", PlaceReference(SeedPlace(id: "che_0007", name: "Kaapi Kiosk", category: .cafe, coordinate: Spots.mylapore, city: .chennai).place(now: Fixture.now))),
            ("place", place),
            ("upload", upload),
            ("upload at an Apple place", VisitUpload(
                id: visitID, place: PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C", city: "chennai"), visitedAt: Fixture.date(15, 13),
                photoPath: upload.photoPath, thumbPath: upload.thumbPath, coordinate: Spots.mylapore, placeLabel: "My corner"
            )),
            ("tombstone", upload.tombstone),
            ("reaction", Reaction(userID: asha.id, createdAt: Fixture.now)),
            ("reaction change", ReactionChange(visitID: visitID, isRemoved: true)),
            ("visit", shared),
            ("report", SocialReport.visit(visitID, reason: "Not a place")),
            ("blocked", BlockedProfile(id: asha.id, handle: "asha_t", displayName: "Asha", blockedAt: Fixture.now)),
            ("push registration", PushRegistration(deviceID: "device-0001", token: Data(repeating: 0xAB, count: 32), environment: .sandbox)),
            ("cursor", SocialCursor(at: "1", id: visitID.rawValue)),
            ("changes", SocialChanges(
                visits: [shared], tombstones: [.init(id: visitID, revision: 2)], places: [place], profiles: [asha], friendships: [friendship],
                nextCursor: SocialCursor(at: "1", id: visitID.rawValue), hasMore: true, serverTime: Fixture.now
            )),
        ]
        for (name, value) in everything + together(at: place) {
            let keys = try AmountWords.keys(of: value)
            #expect(!keys.isEmpty, "\(name) encodes to nothing")
            #expect(WireWords.found(in: keys).isEmpty, "\(name) has a key it must not have")
            seen.formUnion(keys)
        }
        // The checker does catch what it is there for.
        #expect(try !WireWords.found(in: AmountWords.keys(of: Money.inr(paise: 425_00))).isEmpty)
        #expect(WireWords.found(in: ["merchantKey", "entryID", "note", "cardLast4", "discarded", "photo_path"]) == ["cardLast4", "discarded", "entryID", "merchantKey"])
        // And the keys are the server's own, so the live adapter sends these types as they are.
        #expect(seen.isSuperset(of: [
            "id", "handle", "display_name", "avatar_path", "adult_confirmed_at", "consent_at", "user_id", "id_token", "nonce",
            "authorization_code", "status", "requested_by_me", "created_at", "accepted_at", "provider", "provider_place_id", "name", "lat",
            "lng", "city", "category", "place", "visited_at", "note", "photo_path", "thumb_path", "place_label", "deleted", "kind", "visit_id", "removed",
            "place_id", "visible_at", "updated_at", "hidden", "reactions", "target_type", "target_id", "reason", "blocked_at", "device_id",
            "apns_token", "environment", "at", "visits", "tombstones", "places", "profiles", "friendships", "next_cursor", "has_more",
            "server_time", "about", "audience", "close_friends", "suspended",
            "plans", "notes", "replies", "favourites", "owner_id", "starts_at", "settled_option_id", "options", "people", "profile", "answer", "votes",
            "asked_at", "answered_at", "author", "reader", "text", "opened_at", "thanked_at", "guest_id", "sender_id", "position", "reader_id",
            "plans_with_blocked", "revision", "consent_version", "lines", "author_id", "plan_id", "again",
        ]))
        #expect(try AmountWords.keys(of: upload) == [
            "id", "place", "visited_at", "note", "photo_path", "thumb_path", "deleted", "audience", "provider", "name", "lat", "lng", "city", "category",
        ])
    }

    @Test("No table of the social file has a column money or a bank could go in")
    func noAmountColumns() async throws {
        let store = try SocialStore.inMemory(now: Fixture.now)
        let columns = try await store.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").flatMap { table in
                try db.columns(in: table).map { "\(table).\($0.name)" }
            }
        }
        #expect(columns.contains("outbox.wanted") && columns.contains("sharedVisit.note") && columns.count > 60)
        #expect(WireWords.found(in: columns).isEmpty)
    }

    @Test("A visit's place is named by the journal's place, never by what the bank printed")
    func placeNameComesFromThePlace() async throws {
        let journal = try await JournalStore.fixture()
        let ledger = try await LedgerStore.fixture()
        let visit = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), note: "Filter coffee", origin: .photo, moment: Spots.photo(), now: Fixture.now)
        let entry = try await ledger.add(paise: 185_00, merchant: "UPI-KAAPIKIOSK9876@OKBANK", at: Fixture.date(15, 13))
        try await ledger.linkVisit(visit.id, to: entry, now: Fixture.now)

        let store = try SocialStore.inMemory(now: Fixture.now)
        try await store.begin(SocialSession(userID: asha.id, handle: "asha_t", displayName: "Asha"), sharingSince: nil, now: Fixture.now)
        try await store.setJoined(Fixture.now)
        #expect(try await store.queue(visit, at: Spots.kiosk, now: Fixture.now) == .queued)
        let wanted = try #require(try await store.outboxRow(visit.id)).wanted
        #expect(wanted.place.name == "Kaapi Kiosk" && wanted.place.provider == .manual && wanted.place.providerPlaceID == nil)
        let text = String(decoding: try JSONEncoder().encode(wanted), as: UTF8.self)
        for secret in ["KAAPIKIOSK9876", "OKBANK", "Axis", entry.rawValue] {
            #expect(!text.contains(secret))
        }
    }

    // MARK: - The server's shapes

    @Test("A page from the server reads straight into the wire types")
    func decodesTheServersPage() throws {
        // As `changes_since` builds it.
        let json = """
            {
              "visits": [{
                "id": "0b0e4a52-3c1f-4d7e-9a57-0d6f2f6f8a11", "user_id": "5a3c9d1e-7b2f-4c8a-9e61-2f4b6d8a0c13",
                "place_id": "9d8c7b6a-5e4f-4a3b-8c2d-1e0f9a8b7c6d", "visited_at": "2026-12-15T07:30:00Z", "visible_at": "2026-12-15T09:30:00Z",
                "note": "Filter coffee", "photo_path": "5a3c9d1e-7b2f-4c8a-9e61-2f4b6d8a0c13/0b0e4a52-3c1f-4d7e-9a57-0d6f2f6f8a11-abc123def456.jpg",
                "thumb_path": "5a3c9d1e-7b2f-4c8a-9e61-2f4b6d8a0c13/0b0e4a52-3c1f-4d7e-9a57-0d6f2f6f8a11-abc123def456-t.jpg",
                "updated_at": "2026-12-15T07:31:00Z", "hidden": false,
                "reactions": [{"user_id": "7e6d5c4b-3a2f-4e1d-8c9b-0a1b2c3d4e5f", "kind": "paw", "created_at": "2026-12-15T10:00:00Z"}]
              }],
              "tombstones": [{"id": "1c2d3e4f-5a6b-4c7d-8e9f-0a1b2c3d4e5f"}],
              "places": [{
                "id": "9d8c7b6a-5e4f-4a3b-8c2d-1e0f9a8b7c6d", "provider": "seed", "provider_place_id": "che_0007", "name": "Kaapi Kiosk",
                "lat": 13.0339, "lng": 80.2676, "city": "chennai", "category": "cafe"
              }, {
                "id": "2a3b4c5d-6e7f-4a8b-9c0d-1e2f3a4b5c6d", "provider": "manual", "provider_place_id": null, "name": "Terrace Tea",
                "lat": 12.97, "lng": 77.59, "city": null, "category": null
              }],
              "profiles": [{"id": "5a3c9d1e-7b2f-4c8a-9e61-2f4b6d8a0c13", "handle": "asha_t", "display_name": "Asha", "avatar_path": null}],
              "friendships": [{
                "user_id": "5a3c9d1e-7b2f-4c8a-9e61-2f4b6d8a0c13", "status": "accepted", "requested_by_me": true,
                "created_at": "2026-12-01T05:00:00Z", "accepted_at": "2026-12-01T06:00:00Z"
              }],
              "close_friends": ["7e6d5c4b-3a2f-4e1d-8c9b-0a1b2c3d4e5f"], "suspended": false,
              "next_cursor": {"at": "2026-12-15T09:30:00.123456+00:00", "id": "0b0e4a52-3c1f-4d7e-9a57-0d6f2f6f8a11"},
              "has_more": false, "server_time": "2026-12-16T12:30:00Z"
            }
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let page = try decoder.decode(SocialChanges.self, from: Data(json.utf8))
        #expect(page.visits.first?.reactions.first?.kind == .paw && page.visits.first?.note == "Filter coffee")
        #expect(page.visits.first?.visibleAt == page.visits.first.map { $0.visitedAt + 7200 })
        #expect(page.tombstones.map(\.id.rawValue) == ["1c2d3e4f-5a6b-4c7d-8e9f-0a1b2c3d4e5f"])
        #expect(page.places.first?.reference == PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Kaapi Kiosk", coordinate: Spots.mylapore, city: "chennai", category: "cafe"))
        #expect(page.places.last?.reference.provider == .manual && page.places.last?.reference.placeCategory == .other)
        #expect(page.friendships.first?.status == .accepted && page.friendships.first?.isRequestedByMe == true)
        // The cursor is the server's text, finer than a date, handed back as it came.
        #expect(page.nextCursor == SocialCursor(at: "2026-12-15T09:30:00.123456+00:00", id: "0b0e4a52-3c1f-4d7e-9a57-0d6f2f6f8a11"))
        #expect(!page.hasMore)

        // A place goes up and comes back as one flat object.
        let place = try #require(page.places.first)
        let encoder = JSONEncoder()
        #expect(try decoder.decode(SharedPlace.self, from: encoder.encode(place)) == place)
        #expect(try AmountWords.keys(of: place) == ["id", "provider", "provider_place_id", "name", "lat", "lng", "city", "category"])
    }

    @Test("Identifiers and photo paths have the shape the server insists on")
    func pathsAndIdentifiers() {
        let journalID = Visit.ID("3F2504E0-4F89-41D3-9A0C-0305E82C3301")
        let remote = SocialPaths.remoteID(for: journalID)
        #expect(remote.rawValue == "3f2504e0-4f89-41d3-9a0c-0305e82c3301")
        // Anything else still gets a lowercase UUID, the same one every time.
        let odd = SocialPaths.remoteID(for: .init("lunch on the 15th"))
        #expect(SocialPaths.isLowercaseUUID(odd.rawValue) && odd == SocialPaths.remoteID(for: .init("lunch on the 15th")) && odd != remote)

        let token = SocialPaths.randomToken()
        #expect(token.count == 12 && token != SocialPaths.randomToken())
        let photo = SocialPaths.photo(user: asha.id, visit: remote, token: token), thumb = SocialPaths.thumb(user: asha.id, visit: remote, token: token)
        #expect(photo == "\(asha.id.rawValue)/3f2504e0-4f89-41d3-9a0c-0305e82c3301-\(token).jpg" && thumb == photo.replacing(".jpg", with: "-t.jpg"))
        #expect(SocialPaths.isPhotoPath(photo, user: asha.id, visit: remote, thumb: false) && SocialPaths.isPhotoPath(thumb, user: asha.id, visit: remote, thumb: true))
        #expect(!SocialPaths.isPhotoPath(thumb, user: asha.id, visit: remote, thumb: false) && !SocialPaths.isPhotoPath(photo, user: asha.id, visit: odd, thumb: false))
        #expect(SocialPaths.isSample("sample-chai.jpg") && !SocialPaths.isSample(photo))

        // Only a place the user added goes with a name, cut to what the server takes.
        let stall = Place(name: String(repeating: "Long ", count: 30), coordinate: Spots.mylapore, category: .bakery, origin: .manual, createdAt: Fixture.now)
        let reference = PlaceReference(stall)
        #expect(reference.provider == .manual && reference.providerPlaceID == nil && (reference.name?.count ?? 99) <= 80)
        #expect(reference.category == "bakery" && reference.coordinate == Spots.mylapore && reference.city == "chennai")
        #expect(PushRegistration(deviceID: "device-0001", token: Data([0x0A, 0xFF]), environment: .production).token == "0aff")
        #expect("\(AppleCredential.scripted("asha"))" == "AppleCredential(private)")
    }

    @Test("A starter place goes up as its identifier and an Apple place as identifier and city: Apple's name and spot never leave the phone")
    func placesGoUpBare() throws {
        let seed = SeedPlace(id: "che_0007", name: "Kaapi Kiosk", category: .cafe, coordinate: Spots.mylapore, city: .chennai).place(now: Fixture.now)
        #expect(PlaceReference(seed) == PlaceReference(provider: .seed, providerPlaceID: "che_0007"))
        // What the journal holds of an Apple place may be Apple's own name and Apple's own coordinate.
        let found = Place(
            name: "Apple's Name For It", coordinate: Spots.mylapore.moved(north: 2_000), category: .cafe, origin: .apple, appleID: "I1A2B3C",
            createdAt: Fixture.now
        )
        #expect(PlaceReference(found) == PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C", city: "chennai"))
        // The server's own description of either, cut back to what a phone may say.
        let served = PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Kaapi Kiosk", coordinate: Spots.mylapore, city: "chennai", category: "cafe")
        #expect(served.asSent == PlaceReference(seed) && served.isSameListing(as: PlaceReference(seed)) && !served.isSameListing(as: PlaceReference(found)))
        #expect(!PlaceReference(Spots.kiosk).isSameListing(as: PlaceReference(Spots.kiosk)))

        // With a visit there goes what is the user's own: where their photo was taken, and a name if they typed one.
        let spot = Spots.mylapore.moved(north: 40)
        let there = VisitUpload(
            id: visitID, place: PlaceReference(found), visitedAt: Fixture.date(15, 13), note: "Cortado", photoPath: upload.photoPath,
            thumbPath: upload.thumbPath, coordinate: spot, placeLabel: "My corner"
        )
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(there)) as? [String: Any])
        let place = try #require(sent["place"] as? [String: Any])
        #expect(Set(place.keys) == ["provider", "provider_place_id", "city"])
        #expect(sent["lat"] as? Double == spot.latitude && sent["lng"] as? Double == spot.longitude && sent["place_label"] as? String == "My corner")
        #expect(!String(decoding: try JSONEncoder().encode(there), as: UTF8.self).contains("Apple"))
        // Anywhere else the server has the spot already, and the photo's stays on the phone.
        let here = VisitUpload(
            id: visitID, place: PlaceReference(Spots.kiosk), visitedAt: Fixture.date(15, 13), photoPath: upload.photoPath, thumbPath: upload.thumbPath,
            coordinate: spot, placeLabel: "My corner"
        )
        #expect(here.coordinate == nil && here.latitude == nil && here.longitude == nil && here.placeLabel == nil)
        // A tombstone carries none of it.
        let gone = there.tombstone
        #expect(gone.isDeleted && gone.note.isEmpty && gone.coordinate == nil && gone.placeLabel == nil && gone.place == PlaceReference(found))
        #expect(upload.tombstone.place == PlaceReference(provider: .manual, providerPlaceID: nil))
    }

    @Test("What the outbox queues for an Apple place is the identifier and the photo's own spot; one without an identifier stays home")
    func applePlaceInTheOutbox() async throws {
        let journal = try await JournalStore.fixture()
        let spot = Spots.mylapore.moved(north: 40)
        let found = Place(
            id: .init("found"), name: "Apple's Name For It", coordinate: Spots.mylapore.moved(north: 200), category: .cafe, origin: .apple,
            appleID: "I1A2B3C", createdAt: Fixture.now
        )
        let lost = Place(id: .init("lost"), name: "Apple's Other Name", coordinate: Spots.mylapore.moved(east: 900), category: .cafe, origin: .apple, createdAt: Fixture.now)
        try await journal.upsertPlace(found)
        try await journal.upsertPlace(lost)
        let visit = try await journal.addVisit(
            at: found.id, startedAt: Fixture.date(15, 13), note: "Cortado", origin: .photo, moment: Spots.photo(where: spot), now: Fixture.now
        )
        let other = try await journal.addVisit(at: lost.id, startedAt: Fixture.date(15, 14), origin: .photo, moment: Spots.photo("p2"), now: Fixture.now)
        #expect(visit.audience == .friends && other.audience == .friends)

        let store = try SocialStore.inMemory(now: Fixture.now)
        try await store.begin(SocialSession(userID: asha.id, handle: "asha_t", displayName: "Asha"), sharingSince: nil, now: Fixture.now)
        try await store.setJoined(Fixture.now)
        #expect(try await store.queue(visit, at: found, now: Fixture.now) == .queued)
        let wanted = try #require(try await store.outboxRow(visit.id)).wanted
        #expect(wanted.place == PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C", city: "chennai"))
        // The journal can't yet tell a name the user typed from Apple's, so none is sent.
        #expect(wanted.coordinate == spot && wanted.placeLabel == nil)
        let text = String(decoding: try JSONEncoder().encode(wanted), as: UTF8.self)
        #expect(!text.contains("Apple") && !text.contains("name"))
        // Without the identifier there is only Apple's name and spot to tell the place by. Those stay.
        #expect(try await store.queue(other, at: lost, now: Fixture.now) == .notShared)
        #expect(try await store.outbox().count == 1)
    }

    @Test("Food photographed at home doesn't tell friends where home is, nor does a photo that is only for the user")
    func spotAwayFromThePlace() async throws {
        let journal = try await JournalStore.fixture()
        let home = Spots.mylapore.moved(north: 2_000)
        let place = Place(
            id: .init("found"), name: "Apple's Name For It", coordinate: Spots.mylapore, category: .cafe, origin: .apple, appleID: "I1A2B3C", createdAt: Fixture.now
        )
        try await journal.upsertPlace(place)
        let visit = try await journal.addVisit(
            at: place.id, startedAt: Fixture.date(15, 13), note: "Biryani, delivered", origin: .photo, moment: Spots.photo(where: home), now: Fixture.now
        )
        let store = try SocialStore.inMemory(now: Fixture.now)
        try await store.begin(SocialSession(userID: asha.id, handle: "asha_t", displayName: "Asha"), sharingSince: nil, now: Fixture.now)
        try await store.setJoined(Fixture.now)
        #expect(try await store.queue(visit, at: place, now: Fixture.now) == .queued)
        #expect(try #require(try await store.outboxRow(visit.id)).wanted.coordinate == nil)
        func spot(_ visits: [Visit]) -> Coordinate? { OwnPlace.all(places: [place], visits: visits, saved: []).first?.photoSpot }
        #expect(spot([visit]) == nil)

        let there = Spots.mylapore.moved(north: 40)
        var own = try await journal.addVisit(at: place.id, startedAt: Fixture.date(16, 13), origin: .photo, moment: Spots.photo("p2", where: there), now: Fixture.now)
        #expect(spot([visit, own]) == there)
        own.audience = .onlyMe
        own.isAudienceChosen = true
        #expect(spot([visit, own]) == nil)
    }

    // MARK: - Who sees a visit

    @Test("A visit is shared when it has a place and a kept photo and its audience is friends")
    func sharePolicy() {
        func visit(at place: Place? = Spots.kiosk, photo: Moment? = Spots.photo(), audience: Visit.Audience? = nil, on date: Date = Fixture.date(15, 13)) -> Visit {
            Visit(
                placeID: place?.id, startedAt: date, origin: .photo, audience: audience ?? Visit.defaultAudience(at: place?.category),
                isAudienceChosen: audience != nil, moment: photo, createdAt: date
            )
        }
        func shares(_ visit: Visit, at place: Place? = Spots.kiosk, since: Date? = nil) -> Bool {
            SharePolicy.shares(visit, at: place, sharingSince: since, now: Fixture.now)
        }
        #expect(shares(visit()))
        // Until the user chooses, only a café, a restaurant, a bakery or a dessert place is friends.
        #expect(!shares(visit(at: Spots.brewery), at: Spots.brewery))
        #expect(shares(visit(at: Spots.brewery, audience: .friends), at: Spots.brewery))
        var clinic = Spots.kiosk
        clinic.category = .other
        #expect(!shares(visit(at: clinic), at: clinic) && shares(visit(at: clinic, audience: .friends), at: clinic))
        // A visit kept from when "other" places were shared without asking is no longer shared.
        var old = visit(at: clinic)
        old.audience = .friends
        #expect(!old.isAudienceChosen && !shares(old, at: clinic))
        #expect(!shares(visit(audience: .onlyMe)))
        // For close friends is shared too, and says so.
        #expect(shares(visit(audience: .closeFriends)))
        #expect(SharePolicy.circle(of: visit(audience: .closeFriends), at: Spots.kiosk) == .close)
        #expect(SharePolicy.circle(of: visit(), at: Spots.kiosk) == .friends)
        #expect(!shares(visit(photo: nil)))
        #expect(!shares(visit(at: nil), at: nil))
        // A place that isn't the visit's doesn't make it shareable.
        #expect(!shares(visit(), at: Spots.tiffin))
        var sample = Spots.photo()
        sample.fileName = "sample-chai.jpg"
        #expect(!shares(visit(photo: sample)))
        var deleted = visit()
        deleted.deletedAt = Fixture.now
        #expect(!shares(deleted))
        // Past visits only.
        #expect(!shares(visit(on: Fixture.now + 3600)) && shares(visit(on: Fixture.now + 60)))

        // "Not my earlier visits": only what started since, and an earlier one the user picked afterwards.
        let line = Fixture.date(16, 9)
        #expect(!shares(visit(), since: line) && shares(visit(on: Fixture.date(16, 10)), since: line))
        var picked = visit(audience: .friends)
        #expect(!shares(picked, since: line))
        picked.audienceChosenAt = Fixture.date(15, 13)
        // Anything else changed about it is not the user's word on who sees it.
        picked.updatedAt = Fixture.date(16, 11)
        #expect(!shares(picked, since: line))
        picked.audienceChosenAt = Fixture.date(16, 11)
        #expect(shares(picked, since: line))
    }
}
