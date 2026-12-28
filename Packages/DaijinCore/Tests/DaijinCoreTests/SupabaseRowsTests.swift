import Foundation
import Testing
@testable import DaijinCore

@Suite("What goes to and comes from the places server (made-up people and places only)")
struct SupabaseRowsTests {
    private let asha = SocialProfile.ID("11111111-1111-4111-8111-111111111111")
    private let bala = SocialProfile.ID("22222222-2222-4222-8222-222222222222")
    private let visitID = SharedVisit.ID("aaaaaaaa-0000-4000-8000-000000000001")
    private let placeID = SharedPlace.ID("bbbbbbbb-0000-4000-8000-000000000001")

    private var upload: VisitUpload {
        VisitUpload(
            id: visitID, place: PlaceReference(Spots.kiosk), visitedAt: Fixture.date(15, 13), note: "  Filter coffee  ",
            photoPath: SocialPaths.photo(user: asha, visit: visitID, token: "k3Jx9QpL"),
            thumbPath: SocialPaths.thumb(user: asha, visit: visitID, token: "k3Jx9QpL")
        )
    }

    private func object(_ value: some Encodable) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    /// Whether `value` encodes to exactly this JSON object.
    private func sends(_ value: some Encodable, _ expected: [String: Any]) throws -> Bool {
        try object(value).isEqual(to: expected)
    }

    private func isClose(_ date: Date, to other: Date) -> Bool {
        abs(date.timeIntervalSince(other)) < 0.000_01
    }

    // MARK: - Reading

    /// One answer of `changes_since`, written by hand from the SQL that builds it.
    private static let page = """
        {
          "visits": [
            {
              "id": "aaaaaaaa-0000-4000-8000-000000000001",
              "user_id": "11111111-1111-4111-8111-111111111111",
              "place_id": "bbbbbbbb-0000-4000-8000-000000000001",
              "visited_at": "2026-12-15T07:30:00+00:00",
              "visible_at": "2026-12-15T09:30:00+00:00",
              "note": "Filter coffee",
              "photo_path": "11111111-1111-4111-8111-111111111111/aaaaaaaa-0000-4000-8000-000000000001-k3Jx9QpL.jpg",
              "thumb_path": "11111111-1111-4111-8111-111111111111/aaaaaaaa-0000-4000-8000-000000000001-k3Jx9QpL-t.jpg",
              "lat": null,
              "lng": null,
              "place_label": null,
              "updated_at": "2026-12-15T07:31:02.123456+00:00",
              "hidden": false,
              "audience": "close",
              "revision": 3,
              "reactions": [
                {"user_id": "22222222-2222-4222-8222-222222222222", "kind": "paw", "created_at": "2026-12-15T10:00:00.5+00:00"},
                {"user_id": "33333333-3333-4333-8333-333333333333", "kind": "confetti", "created_at": "2026-12-15T10:00:01+00:00"}
              ]
            },
            {
              "id": "aaaaaaaa-0000-4000-8000-000000000002",
              "user_id": "22222222-2222-4222-8222-222222222222",
              "place_id": "bbbbbbbb-0000-4000-8000-000000000002",
              "visited_at": "2026-12-14T13:00:00+00:00",
              "visible_at": "2026-12-14T15:00:00+00:00",
              "note": null,
              "photo_path": null,
              "thumb_path": null,
              "lat": null,
              "lng": null,
              "place_label": null,
              "updated_at": "2026-12-15T07:31:02.123457+00:00",
              "hidden": true,
              "reactions": []
            },
            {
              "id": "aaaaaaaa-0000-4000-8000-000000000004",
              "user_id": "22222222-2222-4222-8222-222222222222",
              "place_id": "bbbbbbbb-0000-4000-8000-000000000003",
              "visited_at": "2026-12-13T13:00:00+00:00",
              "visible_at": "2026-12-13T15:00:00.5+00:00",
              "note": "Cortado",
              "photo_path": "22222222-2222-4222-8222-222222222222/aaaaaaaa-0000-4000-8000-000000000004-Zx81QpLm.jpg",
              "thumb_path": "22222222-2222-4222-8222-222222222222/aaaaaaaa-0000-4000-8000-000000000004-Zx81QpLm-t.jpg",
              "lat": 13.0341,
              "lng": 80.2679,
              "place_label": "My corner",
              "updated_at": "2026-12-15T07:31:02.123457+00:00",
              "hidden": false,
              "reactions": []
            }
          ],
          "tombstones": [{"id": "aaaaaaaa-0000-4000-8000-000000000003"}, {"id": "aaaaaaaa-0000-4000-8000-000000000005", "revision": 2}],
          "places": [
            {
              "id": "bbbbbbbb-0000-4000-8000-000000000001", "provider": "seed", "provider_place_id": "che_0007", "name": "Kaapi Kiosk",
              "lat": 13.0339, "lng": 80.2676, "city": "chennai", "category": "cafe"
            },
            {
              "id": "bbbbbbbb-0000-4000-8000-000000000002", "provider": "manual", "provider_place_id": null, "name": "Corner Stall",
              "lat": 12.9719, "lng": 77.6412, "city": null, "category": null
            },
            {
              "id": "bbbbbbbb-0000-4000-8000-000000000003", "provider": "apple", "provider_place_id": "I63802885C8189B2B", "name": null,
              "lat": null, "lng": null, "city": "chennai", "category": null
            }
          ],
          "profiles": [
            {"id": "11111111-1111-4111-8111-111111111111", "handle": "asha_t", "display_name": "Asha", "avatar_path": null, "about": "Coffee first"},
            {
              "id": "22222222-2222-4222-8222-222222222222", "handle": "bala_t", "display_name": "Bala",
              "avatar_path": "22222222-2222-4222-8222-222222222222/avatar-Face0001.jpg"
            }
          ],
          "friendships": [
            {
              "user_id": "22222222-2222-4222-8222-222222222222", "status": "accepted", "requested_by_me": true,
              "created_at": "2026-12-01T05:00:00.000001+00:00", "accepted_at": "2026-12-02T05:00:00+00:00"
            },
            {
              "user_id": "33333333-3333-4333-8333-333333333333", "status": "pending", "requested_by_me": false,
              "created_at": "2026-12-03T05:00:00+00:00", "accepted_at": null
            }
          ],
          "close_friends": ["22222222-2222-4222-8222-222222222222"],
          "suspended": false,
          "next_cursor": {"at": "2026-12-15T07:31:02.123457+00:00", "id": "aaaaaaaa-0000-4000-8000-000000000003"},
          "has_more": true,
          "server_time": "2026-12-16T12:30:00.654321+00:00"
        }
        """

    @Test("A page of changes is read as the server wrote it: visits, paws, tombstones, places, people and friends")
    func changesPage() throws {
        let changes = try SupabaseRows.changes(from: Data(Self.page.utf8))

        #expect(changes.visits.map(\.id.rawValue) == [
            "aaaaaaaa-0000-4000-8000-000000000001", "aaaaaaaa-0000-4000-8000-000000000002", "aaaaaaaa-0000-4000-8000-000000000004",
        ])
        let mine = try #require(changes.visits.first)
        #expect(mine.userID == asha && mine.placeID == placeID && mine.note == "Filter coffee" && !mine.isHidden)
        #expect(mine.visitedAt == Fixture.date(15, 13) && mine.visibleAt == Fixture.date(15, 15))
        #expect(isClose(mine.updatedAt, to: Fixture.date(15, 13, 1).addingTimeInterval(2.123456)))
        #expect(mine.photoPath == upload.photoPath && mine.thumbPath == upload.thumbPath)
        // A kind of reaction this version doesn't know is left out, not a reason to fail the page.
        #expect(mine.reactions.map(\.userID) == [bala] && mine.reactions.first?.kind == .paw)
        #expect(isClose(try #require(mine.reactions.first).createdAt, to: Fixture.date(15, 15, 30).addingTimeInterval(0.5)))

        let hidden = changes.visits[1]
        #expect(hidden.isHidden && hidden.note == nil && hidden.photoPath == nil && hidden.thumbPath == nil && hidden.reactions.isEmpty)
        #expect(mine.coordinate == nil && mine.placeLabel == nil && hidden.coordinate == nil)

        // At an Apple place the row has no name and no spot. The visit carries its author's own.
        let corner = changes.visits[2]
        #expect(corner.coordinate == Coordinate(latitude: 13.0341, longitude: 80.2679) && corner.placeLabel == "My corner")
        #expect(changes.places[2].id == corner.placeID)
        #expect(changes.places[2].reference == PlaceReference(provider: .apple, providerPlaceID: "I63802885C8189B2B", city: "chennai"))

        // A tombstone is an id, and to its owner how often it was decided who sees the visit.
        #expect(changes.tombstones == [
            .init(id: .init("aaaaaaaa-0000-4000-8000-000000000003")), .init(id: .init("aaaaaaaa-0000-4000-8000-000000000005"), revision: 2),
        ])
        #expect(mine.revision == 3 && hidden.revision == nil)

        #expect(changes.places.map(\.reference.provider) == [.seed, .manual, .apple])
        #expect(changes.places[0].id == placeID && changes.places[0].reference.providerPlaceID == "che_0007")
        #expect(changes.places[0].reference.name == "Kaapi Kiosk" && changes.places[0].reference.placeCategory == .cafe)
        #expect(changes.places[0].reference.coordinate == Spots.mylapore && changes.places[0].reference.city == "chennai")
        #expect(changes.places[1].reference.providerPlaceID == nil && changes.places[1].reference.city == nil)

        #expect(changes.profiles.map(\.handle) == ["asha_t", "bala_t"] && changes.profiles[0].avatarPath == nil)
        #expect(changes.profiles[1].avatarPath == "\(bala.rawValue)/avatar-Face0001.jpg" && changes.profiles[1].displayName == "Bala")

        #expect(changes.friendships.map(\.status) == [.accepted, .pending])
        #expect(changes.friendships[0].userID == bala && changes.friendships[0].isRequestedByMe && changes.friendships[0].acceptedAt != nil)
        #expect(!changes.friendships[1].isRequestedByMe && changes.friendships[1].acceptedAt == nil)

        // Whom a visit is for is said to its owner alone, and a server from before says nothing of any of this.
        #expect(mine.audience == .close && hidden.audience == nil && changes.closeFriends == [bala] && !changes.isSuspended)
        #expect(changes.profiles[0].about == "Coffee first" && changes.profiles[1].about == "")

        #expect(changes.hasMore)
        #expect(isClose(changes.serverTime, to: Fixture.date(16, 18).addingTimeInterval(0.654321)))
    }

    @Test("The cursor goes back to the server as the text it came as, microseconds and all")
    func cursorKeepsItsMicroseconds() throws {
        let changes = try SupabaseRows.changes(from: Data(Self.page.utf8))
        let cursor = try #require(changes.nextCursor)
        #expect(cursor == SocialCursor(at: "2026-12-15T07:31:02.123457+00:00", id: "aaaaaaaa-0000-4000-8000-000000000003"))

        let next = try object(SupabaseRows.ChangesArguments(after: cursor, limit: 200))
        #expect(next.isEqual(to: ["p_cursor": ["at": "2026-12-15T07:31:02.123457+00:00", "id": "aaaaaaaa-0000-4000-8000-000000000003"], "p_limit": 200]))
        // A first read has no cursor at all, and the server's limits are kept.
        #expect(try sends(SupabaseRows.ChangesArguments(after: nil, limit: 0), ["p_limit": 1]))
        #expect(try sends(SupabaseRows.ChangesArguments(after: nil, limit: 9_000), ["p_limit": 500]))
    }

    @Test("An empty page, and one whose cursor is still null, are read")
    func emptyPage() throws {
        let json = """
            {"visits": [], "tombstones": [], "places": [], "profiles": [], "friendships": [], "next_cursor": null,
             "has_more": false, "server_time": "2026-12-16T12:30:00+00:00"}
            """
        let changes = try SupabaseRows.changes(from: Data(json.utf8))
        #expect(changes.visits.isEmpty && changes.nextCursor == nil && !changes.hasMore && changes.serverTime == Fixture.date(16, 18))
    }

    @Test("A place or a friendship of a kind this version doesn't know doesn't stop the page")
    func unknownKinds() throws {
        let json = """
            {"visits": [], "tombstones": [],
             "places": [{"id": "bbbbbbbb-0000-4000-8000-000000000009", "provider": "osm", "provider_place_id": "n42", "name": "Tea Point",
                         "lat": 13.0, "lng": 80.2, "city": "chennai", "category": "tea_room"}],
             "profiles": [],
             "friendships": [{"user_id": "22222222-2222-4222-8222-222222222222", "status": "muted", "requested_by_me": true,
                              "created_at": "2026-12-01T05:00:00+00:00", "accepted_at": null}],
             "next_cursor": null, "has_more": false, "server_time": "2026-12-16T12:30:00Z"}
            """
        let changes = try SupabaseRows.changes(from: Data(json.utf8))
        let place = try #require(changes.places.first).reference
        #expect(place.provider == .manual && place.providerPlaceID == nil && place.name == "Tea Point" && place.placeCategory == .other)
        #expect(changes.friendships.isEmpty)
    }

    @Test("Rows of profiles, of find_profiles and of blocked_profiles are read")
    func people() throws {
        let found = """
            [{"id": "22222222-2222-4222-8222-222222222222", "handle": "bala_t", "display_name": "Bala", "avatar_path": null},
             {"id": "33333333-3333-4333-8333-333333333333", "handle": "bala_two", "display_name": "Bala K",
              "avatar_path": "33333333-3333-4333-8333-333333333333/avatar-Face0002.jpg"}]
            """
        let profiles = try SupabaseRows.profiles(from: Data(found.utf8))
        #expect(profiles == [
            SocialProfile(id: bala, handle: "bala_t", displayName: "Bala"),
            SocialProfile(
                id: .init("33333333-3333-4333-8333-333333333333"), handle: "bala_two", displayName: "Bala K",
                avatarPath: "33333333-3333-4333-8333-333333333333/avatar-Face0002.jpg"
            ),
        ])
        // Someone signed in who hasn't made a profile yet: no row.
        #expect(try SupabaseRows.profiles(from: Data("[]".utf8)).isEmpty)

        let blocked = """
            [{"id": "22222222-2222-4222-8222-222222222222", "handle": "bala_t", "display_name": "Bala",
              "blocked_at": "2026-12-16T12:30:00.25+00:00"}]
            """
        let list = try SupabaseRows.blocked(from: Data(blocked.utf8))
        #expect(list.map(\.id) == [bala] && list.first?.handle == "bala_t" && list.first?.displayName == "Bala")
        #expect(isClose(try #require(list.first).blockedAt, to: Fixture.date(16, 18).addingTimeInterval(0.25)))
    }

    @Test("The one-word answers are read: a place's id, pending or accepted, and whether a friend was removed")
    func scalars() throws {
        #expect(try SupabaseRows.placeID(from: Data("\"bbbbbbbb-0000-4000-8000-000000000001\"".utf8)) == placeID)
        #expect(try SupabaseRows.placeID(from: Data("\"BBBBBBBB-0000-4000-8000-000000000001\"".utf8)) == placeID)
        #expect(throws: (any Error).self) { try SupabaseRows.placeID(from: Data("null".utf8)) }
        #expect(throws: (any Error).self) { try SupabaseRows.placeID(from: Data("\"somewhere\"".utf8)) }
        #expect(try SupabaseRows.friendStatus(from: Data("\"pending\"".utf8)) == .pending)
        #expect(try SupabaseRows.friendStatus(from: Data("\"accepted\"".utf8)) == .accepted)
        #expect(try SupabaseRows.removed(from: Data("true".utf8)))
        #expect(try !SupabaseRows.removed(from: Data("false".utf8)))
        // A server from before there were revisions answers nothing.
        #expect(SupabaseRows.revision(from: Data("7".utf8)) == 7)
        #expect(SupabaseRows.revision(from: Data()) == nil && SupabaseRows.revision(from: Data("null".utf8)) == nil)
        // Whether Apple heard. Silence and a new word are both "tell the user".
        #expect(SupabaseRows.appleOutcome(from: Data(#"{"deleted": true, "apple": "revoked", "files": 2}"#.utf8)) == .revoked)
        #expect(SupabaseRows.appleOutcome(from: Data(#"{"deleted": true, "apple": "no_token", "files": 0}"#.utf8)) == .noToken)
        // Stopped half way isn't gone, and is no lost answer either.
        #expect(SupabaseRows.deletionFailure(status: 500, data: Data(#"{"error": "delete_failed", "step": "file_list_failed"}"#.utf8)) == .halfDeleted)
        #expect(SupabaseRows.deletionFailure(status: 503, data: Data("<html>".utf8)) == .offline)
        #expect(SupabaseRows.deletionFailure(status: 401, data: Data()) == .signedOut)
        for text in [#"{"deleted": true, "apple": "asleep"}"#, #"{"deleted": true}"#, ""] {
            #expect(SupabaseRows.appleOutcome(from: Data(text.utf8)) == .unknown)
        }
        #expect(!AppleOutcome.revoked.needsUser && AppleOutcome.unknown.needsUser && AppleOutcome.failed.needsUser)
    }

    @Test("Something that isn't the answer is an error, never a half-read page")
    func malformed() {
        #expect(throws: (any Error).self) { try SupabaseRows.changes(from: Data("{\"visits\": []}".utf8)) }
        #expect(throws: (any Error).self) { try SupabaseRows.changes(from: Data("<html>".utf8)) }
        let badTime = Self.page.replacing("2026-12-16T12:30:00.654321+00:00", with: "yesterday")
        #expect(throws: (any Error).self) { try SupabaseRows.changes(from: Data(badTime.utf8)) }
        #expect(throws: (any Error).self) { try SupabaseRows.profiles(from: Data("{}".utf8)) }
    }

    // MARK: - Times

    @Test("Postgres times are read with any number of digits, either separator and any offset", arguments: [
        ("2026-12-15T07:30:00+00:00", 0.0),
        ("2026-12-15T07:30:00Z", 0.0),
        ("2026-12-15 07:30:00+00", 0.0),
        ("2026-12-15T13:00:00+05:30", 0.0),
        ("2026-12-15T13:00:00+0530", 0.0),
        ("2026-12-15T02:30:00-05:00", 0.0),
        ("2026-12-15T07:30:00.1+00:00", 0.1),
        ("2026-12-15T07:30:00.123456+00:00", 0.123456),
        ("2026-12-15T07:30:00.123456789Z", 0.123456789),
        ("2026-12-15T07:30:59.999999+00:00", 59.999999),
    ])
    func times(text: String, seconds: Double) throws {
        let date = try #require(SupabaseRows.date(text))
        #expect(isClose(date, to: Fixture.date(15, 13).addingTimeInterval(seconds)))
    }

    @Test("What isn't a time is not read as one", arguments: [
        "", "yesterday", "2026-12-15", "2026-12-15T07:30:00", "2026-13-15T07:30:00Z", "2026-12-15T25:30:00Z", "2026-12-15T07:30:00.Z",
        "2026-12-15T07:30:00+00:00 and more", "infinity", "2026-12-15T07:30:00.1234567890Z",
    ])
    func notTimes(text: String) {
        #expect(SupabaseRows.date(text) == nil)
    }

    @Test("The phone writes times in UTC with milliseconds, and reads its own writing")
    func writtenTimes() throws {
        #expect(SupabaseRows.text(Fixture.date(15, 13)) == "2026-12-15T07:30:00.000Z")
        let odd = Fixture.date(15, 13).addingTimeInterval(1.25)
        #expect(SupabaseRows.text(odd) == "2026-12-15T07:30:01.250Z")
        #expect(SupabaseRows.date(SupabaseRows.text(odd)) == odd)
        // Leap days and the far ends of the calendar land on the right day.
        #expect(SupabaseRows.date("2028-02-29T00:00:00Z") == Date(timeIntervalSince1970: 1_835_395_200))
        #expect(SupabaseRows.date("1970-01-01T00:00:00Z") == Date(timeIntervalSince1970: 0))
        #expect(SupabaseRows.date("1969-12-31T23:59:59Z") == Date(timeIntervalSince1970: -1))
    }

    // MARK: - Writing

    @Test("A profile goes up with the two confirmations and no picture")
    func profileWrite() throws {
        let draft = ProfileDraft(handle: " Asha_T ", displayName: " Asha ", adultConfirmedAt: Fixture.date(15, 13), consentAt: Fixture.date(15, 13, 1))
        #expect(try sends(SupabaseRows.ProfileWrite(draft, userID: .init(asha.rawValue.uppercased())), [
            "id": asha.rawValue, "handle": "asha_t", "display_name": "Asha", "adult_confirmed_at": "2026-12-15T07:30:00.000Z",
            "consent_at": "2026-12-15T07:31:00.000Z",
        ]))
        // From an iPhone they weren't said on, they aren't mentioned, and the server keeps its own.
        let rename = ProfileDraft(handle: "asha_t", displayName: "Asha K")
        #expect(!rename.isComplete)
        #expect(try sends(SupabaseRows.ProfileWrite(rename, userID: asha), [
            "id": asha.rawValue, "handle": "asha_t", "display_name": "Asha K",
        ]))
    }

    @Test("A place is told with all seven arguments, null where it has none")
    func placeArguments() throws {
        let nowhere = PlaceReference(provider: .manual, providerPlaceID: nil, name: "Kaapi Kiosk", coordinate: Spots.mylapore, category: "cafe")
        #expect(try sends(SupabaseRows.PlaceArguments(nowhere), [
            "p_provider": "manual", "p_provider_place_id": NSNull(), "p_name": "Kaapi Kiosk", "p_lat": 13.0339, "p_lng": 80.2676,
            "p_city": NSNull(), "p_category": "cafe",
        ]))
        // The journal works a place's city out from where it is.
        #expect(SupabaseRows.PlaceArguments(PlaceReference(Spots.kiosk)).city == "chennai")
        // A starter place is its identifier and six nulls: the server has the rest, and takes it from no phone.
        let seed = SeedPlace(id: "che_0007", name: "Kaapi  Kiosk\n", category: .cafe, coordinate: Spots.mylapore, city: .chennai).place(now: Fixture.now)
        let bare: [String: Any] = [
            "p_provider": "seed", "p_provider_place_id": "che_0007", "p_name": NSNull(), "p_lat": NSNull(), "p_lng": NSNull(), "p_city": NSNull(),
            "p_category": NSNull(),
        ]
        #expect(try sends(SupabaseRows.PlaceArguments(PlaceReference(seed)), bare))
        let served = PlaceReference(provider: .seed, providerPlaceID: "che_0007", name: "Kaapi Kiosk", coordinate: Spots.mylapore, city: "chennai", category: "cafe")
        #expect(try sends(SupabaseRows.PlaceArguments(served), bare))
        // An Apple place is its identifier and city, even from a reference that holds more: Apple's name and spot are never sent.
        let apple = PlaceReference(provider: .apple, providerPlaceID: "I63802885C8189B2B", name: "Apple's Name", coordinate: Spots.mylapore, city: "Chennai ", category: "Cafe")
        #expect(try sends(SupabaseRows.PlaceArguments(apple), [
            "p_provider": "apple", "p_provider_place_id": "I63802885C8189B2B", "p_name": NSNull(), "p_lat": NSNull(), "p_lng": NSNull(),
            "p_city": "chennai", "p_category": NSNull(),
        ]))
        let found = Place(name: "Apple's Name", coordinate: Spots.mylapore, category: .cafe, origin: .apple, appleID: "I63802885C8189B2B", createdAt: Fixture.now)
        #expect(SupabaseRows.PlaceArguments(PlaceReference(found)) == SupabaseRows.PlaceArguments(apple))
        // A city or a kind the column would refuse is left out; the place still goes up.
        let odd = PlaceReference(provider: .manual, providerPlaceID: "x", name: "Stall", coordinate: Spots.mylapore, city: "Chennai-600004", category: "café")
        #expect(SupabaseRows.PlaceArguments(odd).city == nil && SupabaseRows.PlaceArguments(odd).category == nil)
        #expect(SupabaseRows.PlaceArguments(odd).providerPlaceID == nil)
    }

    /// The visit inside the arguments of `save_visit`.
    private func row(_ write: SupabaseRows.VisitWrite) throws -> NSDictionary {
        try #require(try object(write)["p_visit"] as? NSDictionary)
    }

    @Test("A visit goes up with nine columns of its own and who it is for, nothing of whose it is, and a spot and label only at an Apple place")
    func visitWrite() throws {
        #expect(try sends(SupabaseRows.VisitWrite(upload, placeID: placeID), [
            "p_visit": [
                "id": visitID.rawValue, "place_id": placeID.rawValue, "visited_at": "2026-12-15T07:30:00.000Z",
                "note": "Filter coffee", "photo_path": "\(asha.rawValue)/\(visitID.rawValue)-k3Jx9QpL.jpg",
                "thumb_path": "\(asha.rawValue)/\(visitID.rawValue)-k3Jx9QpL-t.jpg", "lat": NSNull(), "lng": NSNull(), "place_label": NSNull(),
            ] as [String: Any],
            "p_audience": "friends", "p_revision": NSNull(), "p_again": false,
        ]))
        // What the phone knows of who sees it, and whether the user chose that here.
        let again = try object(SupabaseRows.VisitWrite(upload, placeID: placeID, revision: 4, again: true))
        #expect(again["p_revision"] as? Int == 4 && again["p_again"] as? Bool == true)
        var narrow = upload
        narrow.audience = .close
        #expect(try object(SupabaseRows.VisitWrite(narrow, placeID: placeID))["p_audience"] as? String == "close")
        // Where the user's own photo was taken, and the name they typed.
        let spot = Spots.mylapore.moved(north: 40)
        let corner = VisitUpload(
            id: visitID, place: PlaceReference(provider: .apple, providerPlaceID: "I63802885C8189B2B", city: "chennai"), visitedAt: upload.visitedAt,
            photoPath: upload.photoPath, thumbPath: upload.thumbPath, coordinate: spot, placeLabel: "  My   corner "
        )
        let sent = try row(SupabaseRows.VisitWrite(corner, placeID: placeID))
        #expect(sent["lat"] as? Double == spot.latitude && sent["lng"] as? Double == spot.longitude && sent["place_label"] as? String == "My corner")
        // Put on a visit anywhere else by hand, they are still not sent.
        var forged = upload
        (forged.latitude, forged.longitude, forged.placeLabel) = (13, 80, "Renamed")
        let kept = try row(SupabaseRows.VisitWrite(forged, placeID: placeID))
        #expect(kept["lat"] is NSNull && kept["lng"] is NSNull && kept["place_label"] is NSNull)
        var quiet = upload
        quiet.note = " \n "
        #expect(try row(SupabaseRows.VisitWrite(quiet, placeID: placeID))["note"] is NSNull)
        // An identifier in capitals is sent in lowercase: the photo paths are checked against it.
        let loud = VisitUpload(id: .init(visitID.rawValue.uppercased()), place: upload.place, visitedAt: upload.visitedAt, photoPath: upload.photoPath, thumbPath: upload.thumbPath)
        #expect(SupabaseRows.VisitWrite(loud, placeID: placeID).id == visitID.rawValue)
    }

    @Test("What the user wants to hear of, and a close friend, go up as the server names them")
    func circleWrites() throws {
        let choices = PushChoices(off: [.visits, .paws], bells: [bala], quietFrom: 60, quietTo: 420, timeZone: "Asia/Kolkata")
        let bare: [String: Any] = ["user_id": asha.rawValue, "off": ["paws", "visits"], "bells": [bala.rawValue], "quiet_from": 60, "quiet_to": 420, "time_zone": "Asia/Kolkata"]
        // Who is muted is only said by a phone that is sent pushes.
        #expect(try sends(SupabaseRows.NoticeWrite(choices, silent: nil, userID: asha), bare))
        #expect(try sends(SupabaseRows.NoticeWrite(choices, silent: [bala], userID: asha), bare.merging(["silent": [bala.rawValue]]) { $1 }))
        #expect(try sends(SupabaseRows.CloseArguments(bala, true), ["p_friend": bala.rawValue, "p_is_close": true]))
    }

    @Test("A tombstone sets deleted_at and nothing else, on the row with this id and user")
    func visitRemoval() throws {
        let removal = SupabaseRows.VisitRemoval(upload.tombstone, userID: asha, at: Fixture.date(16, 18))
        #expect(try sends(removal, ["deleted_at": "2026-12-16T12:30:00.000Z"]))
        #expect(removal.id == visitID.rawValue && removal.userID == asha.rawValue)
    }

    @Test("What the user wrote goes whole, too long or not; only a place's name is cut to what the server counts, which is code points")
    func limits() throws {
        let flags = String(repeating: "🇮🇳", count: 200)
        var long = upload
        long.note = flags
        // The server refuses it, and the user is told. Half of it would go up without a word.
        #expect(SupabaseRows.VisitWrite(long, placeID: placeID).note == flags)

        let name = String(repeating: "Kaapi ", count: 30)
        let place = try #require(SupabaseRows.PlaceArguments(PlaceReference(provider: .manual, providerPlaceID: nil, name: name, coordinate: Spots.mylapore)).name)
        #expect(place.unicodeScalars.count <= PlaceReference.nameLimit && place.hasPrefix("Kaapi Kaapi") && !place.hasSuffix(" "))
        var labelled = VisitUpload(
            id: visitID, place: PlaceReference(provider: .apple, providerPlaceID: "I63802885C8189B2B"), visitedAt: upload.visitedAt,
            photoPath: upload.photoPath, thumbPath: upload.thumbPath
        )
        labelled.placeLabel = name
        let label = try #require(SupabaseRows.VisitWrite(labelled, placeID: placeID).placeLabel)
        #expect(label.unicodeScalars.count <= VisitUpload.labelLimit && label.hasPrefix("Kaapi Kaapi") && !label.hasSuffix(" "))

        let flagged = try #require(SupabaseRows.PlaceArguments(PlaceReference(provider: .manual, providerPlaceID: nil, name: flags, coordinate: Spots.mylapore)).name)
        #expect(ServerText.length(flagged) == PlaceReference.nameLimit && flagged.last == "🇮🇳")

        let reason = String(repeating: "é", count: 600)
        #expect(SupabaseRows.ReportArguments(.visit(visitID, reason: " " + reason)).reason == reason)
    }

    @Test("Paws, device tokens and the arguments of every function have the server's names")
    func smallWrites() throws {
        #expect(try sends(SupabaseRows.ReactionWrite(ReactionChange(visitID: visitID), userID: bala), [
            "visit_id": visitID.rawValue, "user_id": bala.rawValue, "kind": "paw",
        ]))
        let registration = PushRegistration(deviceID: "device-0001", token: Data(repeating: 0xAB, count: 32), environment: .sandbox)
        #expect(try sends(SupabaseRows.PushTokenWrite(registration, userID: asha), [
            "user_id": asha.rawValue, "device_id": "device-0001", "apns_token": String(repeating: "ab", count: 32), "environment": "sandbox",
        ]))
        #expect(try sends(SupabaseRows.HandlePrefix("@Ba"), ["handle_prefix": "@Ba"]))
        #expect(try sends(SupabaseRows.Target(bala), ["target": bala.rawValue]))
        #expect(try sends(SupabaseRows.Other(.init(bala.rawValue.uppercased())), ["other": bala.rawValue]))
        #expect(try sends(SupabaseRows.ReportArguments(.visit(visitID, reason: " Not a place ")), [
            "target_type": "visit", "target_id": visitID.rawValue, "reason": "Not a place",
        ]))
        #expect(try sends(SupabaseRows.ReportArguments(.profile(bala, reason: "Pretending")), [
            "target_type": "profile", "target_id": bala.rawValue, "reason": "Pretending",
        ]))
        #expect(try sends(SupabaseRows.ReportArguments(.planLine(.init(visitID.rawValue), reason: "Rude")), [
            "target_type": "plan_line", "target_id": visitID.rawValue, "reason": "Rude",
        ]))
        #expect(try sends(SupabaseRows.AgreeArguments(2), ["p_version": 2]))
        #expect(try sends(SupabaseRows.AppleTokenBody(authorizationCode: "made-up-code"), ["authorization_code": "made-up-code"]))
        #expect(try sends(SupabaseRows.DeleteAccountBody(), ["confirm": "delete"]))
    }

    // MARK: - No money, no bank, no ledger

    /// An Apple place with what is the user's own beside it.
    private var corner: TogetherPlace {
        TogetherPlace(
            place: SharedPlace(id: .init("local.corner"), reference: PlaceReference(provider: .apple, providerPlaceID: "I1A2B3C", city: "chennai")),
            label: " My  corner ", photoSpot: Spots.mylapore
        )
    }
    private var plan: PlanDraft {
        PlanDraft(
            id: .init("0F0F0F0F-0000-4000-8000-0000000000C1"), startsAt: Fixture.date(18, 20),
            options: [.init(id: .init("0F0F0F0F-0000-4000-8000-0000000000D1"), spot: corner), .init(id: .init("0F0F0F0F-0000-4000-8000-0000000000D2"), spot: TogetherPlace(Spots.kiosk))], people: [bala]
        )
    }
    private var line: PlanLineDraft {
        PlanLineDraft(id: .init("0F0F0F0F-0000-4000-8000-0000000000E1"), planID: plan.id, text: " Running late ")
    }
    private var note: NoteDraft { NoteDraft(readerID: bala, spot: corner, text: " Try the podi ") }
    private var reply: ReplyDraft { ReplyDraft(visitID: visitID, guestID: bala, text: String(repeating: "é", count: 300)) }

    @Test("Plans, notes, replies and favourites go up in the server's shape, with a label and a spot only at an Apple place")
    func togetherWrites() throws {
        let sent = SupabaseRows.PlanArguments(plan, placeIDs: [placeID, .init(placeID.rawValue.uppercased())])
        #expect(sent.plan == plan.id.rawValue.lowercased() && sent.people == [bala.rawValue] && sent.startsAt == SupabaseRows.text(plan.startsAt))
        #expect(sent.options.map(\.id) == plan.options.map { $0.id.rawValue.lowercased() } && Set(sent.options.map(\.placeID)) == [placeID.rawValue])
        #expect(sent.options[0].placeLabel == "My corner" && sent.options[0].latitude == Spots.mylapore.latitude)
        #expect(sent.options[1].placeLabel == nil && sent.options[1].latitude == nil && sent.options[1].longitude == nil)
        #expect(SupabaseRows.NoteArguments(note, placeID: placeID).text == "Try the podi")
        // Too long for the server, and sent as it is all the same: it is refused and kept as not sent.
        #expect(SupabaseRows.ReplyArguments(reply).text == reply.text)
        #expect(sent.again == [])
        var asking = plan
        asking.again = [.init(bala.rawValue.uppercased())]
        #expect(SupabaseRows.PlanArguments(asking, placeIDs: [placeID, placeID]).again == [bala.rawValue])
        #expect(try sends(SupabaseRows.PlanLineArguments(line), [
            "p_plan": plan.id.rawValue.lowercased(), "p_id": line.id.rawValue.lowercased(), "p_text": "Running late",
        ]))
        #expect(try sends(SupabaseRows.PlanLineArgument(line.id), ["p_id": line.id.rawValue.lowercased()]))
    }

    private static let togetherPage = """
        {"plans": [{"id": "0f0f0f0f-0000-4000-8000-0000000000c1", "owner_id": "u1", "starts_at": "2026-12-18T14:30:00+00:00", "status": "settled",
          "settled_option_id": "o2", "updated_at": "2026-12-16T10:00:00.123456+00:00",
          "options": [
            {"id": "o1", "place": {"id": "p1", "provider": "seed", "provider_place_id": "che_0007", "name": "Kaapi Kiosk", "lat": 13.03, "lng": 80.26, "city": "chennai", "category": "cafe"}, "place_label": null, "lat": null, "lng": null},
            {"id": "o2", "place": {"id": "p2", "provider": "apple", "provider_place_id": "I1A2B3C", "name": null, "lat": null, "lng": null, "city": null, "category": null}, "place_label": "My corner", "lat": 13.0, "lng": 80.2}],
          "people": [
            {"profile": {"id": "u1", "handle": "asha", "display_name": "Asha", "avatar_path": null}, "answer": "in", "votes": ["o2"], "asked_at": "2026-12-15T10:00:00+00:00", "answered_at": "2026-12-15T10:00:00+00:00"},
            {"profile": {"id": "u2", "handle": "bala", "display_name": "Bala", "avatar_path": "u2/avatar-abc123.jpg"}, "answer": null, "votes": [], "asked_at": "2026-12-15T10:00:00+00:00", "answered_at": null}],
          "lines": [{"id": "l1", "author_id": "u2", "text": "Running late", "at": "2026-12-16T11:00:00+00:00"}]},
          {"id": "later", "owner_id": "u1", "starts_at": "2026-12-18T14:30:00+00:00", "status": "postponed", "settled_option_id": null, "updated_at": "2026-12-16T10:00:00+00:00", "options": [], "people": []}],
         "notes": [{"id": "n1", "author": {"id": "u1", "handle": "asha", "display_name": "Asha", "avatar_path": null}, "reader": {"id": "u2", "handle": "bala", "display_name": "Bala", "avatar_path": null},
          "place": {"id": "p1", "provider": "seed", "provider_place_id": "che_0007", "name": "Kaapi Kiosk", "lat": 13.03, "lng": 80.26, "city": "chennai", "category": "cafe"},
          "place_label": null, "lat": null, "lng": null, "text": null, "created_at": "2026-12-15T10:00:00+00:00", "opened_at": null, "thanked_at": null}],
         "replies": [{"id": "r1", "visit_id": "v1", "guest_id": "u2", "sender_id": "u1", "text": "Saturday", "created_at": "2026-12-15T10:00:00+00:00"}],
         "favourites": [{"user_id": "u1", "position": 0, "place": {"id": "p2", "provider": "apple", "provider_place_id": "I1A2B3C", "name": null, "lat": null, "lng": null, "city": null, "category": null}, "place_label": null, "lat": null, "lng": null}],
         "plans_with_blocked": ["0f0f0f0f-0000-4000-8000-0000000000c1"],
         "server_time": "2026-12-16T12:30:00+00:00"}
        """

    @Test("The answer of together() is read whole, and each key in it is one the migration writes")
    func togetherAnswer() throws {
        let answer = try SupabaseRows.together(from: Data(Self.togetherPage.utf8))
        // A state from a newer server isn't shown.
        let plan = try #require(answer.plans.first)
        #expect(answer.plans.count == 1 && plan.status == .settled && plan.settledOptionID == plan.options[1].id && plan.people[0].votes == [plan.options[1].id])
        #expect(plan.options[0].spot.name == "Kaapi Kiosk" && plan.options[1].spot.name == "My corner" && plan.options[1].spot.applePlaceID == "I1A2B3C")
        #expect(plan.options[1].spot.coordinate == Coordinate(latitude: 13.0, longitude: 80.2) && plan.people[1].answer == nil)
        #expect(answer.notes[0].text == nil && answer.notes[0].openedAt == nil && answer.replies[0].text == "Saturday" && answer.favourites[0].position == 0)
        #expect(try SupabaseRows.noteText(from: Data("\"Try the podi\"".utf8)) == "Try the podi")
        #expect(answer.plansWithBlocked == [plan.id])
        #expect(plan.lines == [PlanLine(id: .init("l1"), authorID: .init("u2"), text: "Running late", at: Fixture.date(16, 16, 30))])
        // One from before there were lines.
        let page = try #require(try JSONSerialization.jsonObject(with: Data(Self.togetherPage.utf8)) as? [String: Any])
        var first = try #require((page["plans"] as? [[String: Any]])?.first)
        first["lines"] = nil
        let bare = try JSONSerialization.data(withJSONObject: page.merging(["plans": [first]]) { $1 })
        #expect(try SupabaseRows.together(from: bare).plans.first?.lines == [])
        // A server that doesn't tell yet is read as well.
        let older = #"{"plans": [], "notes": [], "replies": [], "favourites": [], "server_time": "2026-12-16T12:30:00+00:00"}"#
        #expect(try SupabaseRows.together(from: Data(older.utf8)).plansWithBlocked.isEmpty)

        let sql = try #require(try Self.sql().components(separatedBy: "create function private.place_json(").last)
        let keys = Self.keys(in: try JSONSerialization.jsonObject(with: Data(Self.togetherPage.utf8)))
        #expect(WireWords.found(in: keys).isEmpty)
        for key in keys { #expect(sql.contains("'\(key)'"), "together() never writes \(key)") }
        // The phone stops where the server does.
        let all = try Self.sql()
        #expect(all.contains("private.clean_line(p_text, \(LeftNote.textLimit))") && all.contains("private.clean_line(p_text, \(VisitReply.textLimit))"))
        #expect(all.contains("p_plan, me, private.clean_line(p_text, \(PlanLine.textLimit))") && all.contains("limit \(PlanLine.most)\n"))
        #expect(all.contains("jsonb_array_length(p_options) not between 1 and \(SharedPlan.mostPlaces)"))
        #expect(all.contains("cardinality(asked) not between 1 and \(SharedPlan.mostFriends)") && all.contains("jsonb_array_length(p_places) > \(Favourite.most)"))
        #expect(all.contains("interval '\(Int(SharedPlan.furthestAhead / 86_400)) days'"))
    }

    private var everythingSent: [(String, any Encodable)] {
        [
            ("profile", SupabaseRows.ProfileWrite(ProfileDraft(handle: "asha_t", displayName: "Asha", about: "Coffee first", adultConfirmedAt: Fixture.now, consentAt: Fixture.now), userID: asha)),
            ("place", SupabaseRows.PlaceArguments(PlaceReference(Spots.kiosk))),
            ("visit", SupabaseRows.VisitWrite(upload, placeID: placeID, revision: 1, again: true)),
            ("tombstone", SupabaseRows.VisitRemoval(upload.tombstone, userID: asha, at: Fixture.now)),
            ("paw", SupabaseRows.ReactionWrite(ReactionChange(visitID: visitID), userID: asha)),
            ("device", SupabaseRows.PushTokenWrite(PushRegistration(deviceID: "device-0001", token: Data(repeating: 1, count: 32), environment: .production), userID: asha)),
            ("search", SupabaseRows.HandlePrefix("ba")),
            ("invitation", SupabaseRows.InvitedHandle("bala_t")),
            ("found by search", SupabaseRows.FindableWrite(false)),
            ("target", SupabaseRows.Target(bala)),
            ("other", SupabaseRows.Other(bala)),
            ("report", SupabaseRows.ReportArguments(.visit(visitID, reason: "Not a place"))),
            ("choices", SupabaseRows.NoticeWrite(PushChoices(), silent: [bala], userID: asha)),
            ("close friend", SupabaseRows.CloseArguments(bala, true)),
            ("first read", SupabaseRows.ChangesArguments(after: nil, limit: 200)),
            ("next read", SupabaseRows.ChangesArguments(after: SocialCursor(at: "2026-12-15T07:31:02.123457+00:00", id: visitID.rawValue), limit: 200)),
            ("plan", SupabaseRows.PlanArguments(plan, placeIDs: [placeID, placeID])),
            ("answer", SupabaseRows.AnswerArguments(plan.id, .in, votes: plan.options.map(\.id))),
            ("settling", SupabaseRows.SettleArguments(plan.id, plan.options[0].id)),
            ("one plan", SupabaseRows.PlanArgument(plan.id)),
            ("note", SupabaseRows.NoteArguments(note, placeID: placeID)),
            ("one note", SupabaseRows.NoteArgument(note.id)),
            ("reply", SupabaseRows.ReplyArguments(reply)),
            ("one reply", SupabaseRows.ReplyArgument(reply.id)),
            ("favourites", SupabaseRows.FavouritesArguments([corner, TogetherPlace(Spots.kiosk)], placeIDs: [placeID, placeID])),
            ("line on a plan", SupabaseRows.PlanLineArguments(line)),
            ("one line", SupabaseRows.PlanLineArgument(line.id)),
            ("agreement", SupabaseRows.AgreeArguments(1)),
            ("apple code", SupabaseRows.AppleTokenBody(authorizationCode: "made-up-code")),
            ("delete", SupabaseRows.DeleteAccountBody()),
        ]
    }

    @Test("Nothing sent to the server has a key for an amount, an account, a card, a shop's bank name, an email or a ledger entry")
    func noMoneyKeys() throws {
        var seen: Set<String> = []
        for (name, value) in everythingSent {
            let keys = try AmountWords.keys(of: value)
            #expect(!keys.isEmpty, "\(name) encodes to nothing")
            #expect(WireWords.found(in: keys).isEmpty, "\(name) has a key it must not have")
            seen.formUnion(keys)
        }
        #expect(seen == [
            "id", "handle", "display_name", "adult_confirmed_at", "consent_at", "p_provider", "p_provider_place_id", "p_name", "p_lat",
            "p_lng", "p_city", "p_category", "user_id", "place_id", "visited_at", "note", "photo_path", "thumb_path", "lat", "lng", "place_label",
            "deleted_at",
            "visit_id", "kind", "device_id", "apns_token", "environment", "handle_prefix", "target", "other", "target_type", "target_id",
            "p_plan", "p_starts_at", "p_options", "p_people", "p_answer", "p_votes", "p_option", "p_note", "p_reader", "p_place", "p_text", "p_place_label",
            "p_reply", "p_visit", "p_guest", "p_places",
            "about", "p_audience", "p_friend", "p_is_close", "off", "bells", "silent", "quiet_from", "quiet_to", "time_zone",
            "p_handle", "findable", "p_revision", "p_again", "p_id", "p_version",
            "reason", "p_cursor", "p_limit", "at", "authorization_code", "confirm",
        ])
        // Table, function and bucket names are checked the same way.
        let names = SupabaseRows.Table.allCases.map(\.rawValue) + SupabaseRows.Function.allCases.map(\.rawValue)
            + [SupabaseRows.bucket, SupabaseRows.profileColumns]
        #expect(WireWords.found(in: names).isEmpty)
        // The one "account" is the user's own on Daijin, in the name of the function that deletes it.
        #expect(SupabaseRows.EdgeFunction.allCases.map(\.rawValue) == ["apple-token", "delete-account"])
        // And nothing the phone reads back is named after one either.
        let read = try JSONSerialization.jsonObject(with: Data(Self.page.utf8))
        #expect(WireWords.found(in: Self.keys(in: read)).isEmpty)
    }

    private static func keys(in object: Any) -> Set<String> {
        if let dictionary = object as? [String: Any] {
            return dictionary.reduce(into: Set(dictionary.keys)) { $0.formUnion(keys(in: $1.value)) }
        }
        return (object as? [Any])?.reduce(into: Set<String>()) { $0.formUnion(keys(in: $1)) } ?? []
    }

    // MARK: - Held against the SQL

    private static let backend = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "backend/supabase")

    /// Every migration, in order, as one text.
    private static func sql() throws -> String {
        let folder = backend.appending(path: "migrations")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sql" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// The argument names of the newest definition of a public function.
    private static func arguments(of function: String, in sql: String) throws -> [String] {
        let pattern = try Regex("create (?:or replace )?function public\\.\(function)\\(([^)]*)\\)").dotMatchesNewlines()
        let list = try #require(sql.matches(of: pattern).last?.output[1].substring)
        return list.split(separator: ",").compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) }
    }

    /// The names in `returns table (...)` of a public function.
    private static func resultColumns(of function: String, in sql: String) throws -> Set<String> {
        let pattern = try Regex("function public\\.\(function)\\([^)]*\\)\\s*returns table \\(([^)]*)\\)").dotMatchesNewlines()
        let list = try #require(sql.matches(of: pattern).last?.output[1].substring)
        return Set(list.split(separator: ",").compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) })
    }

    /// The columns a signed-in user may insert or update in a table.
    private static func granted(_ action: String, on table: String, in sql: String) throws -> Set<String> {
        let pattern = try Regex("grant \(action) \\(([^)]*)\\)\\s+on public\\.\(table) to authenticated").dotMatchesNewlines()
        // The newest grant is the one in force: a later migration takes the earlier one back and states it again.
        let list = try #require(sql.matches(of: pattern).last?.output[1].substring)
        // A column added later comes with a grant of its own, for both actions at once.
        let later = try Regex("grant insert \\(([^)]*)\\), update \\([^)]*\\)\\s+on public\\.\(table) to authenticated")
        let added = sql.matches(of: later).compactMap { $0.output[1].substring }
        return Set(([list] + added).joined(separator: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    @Test("The pretend server's limits, word lists and waits are the ones in the migrations")
    func scriptedServerMatchesTheSQL() throws {
        // Comments set aside: one of them shows how to add a word.
        let sql = try Self.sql().split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.drop(while: \.isWhitespace).hasPrefix("--") }.joined(separator: "\n")

        let rows = sql.components(separatedBy: "insert into private.limits (name, value) values").dropFirst()
            .compactMap { $0.components(separatedBy: ";").first }.joined()
        var limits: [String: Int] = [:]
        for match in rows.matches(of: /\('([a-z_]+)',\s*(\d+)\)/) { limits[String(match.1)] = Int(match.2) }
        #expect(limits == ScriptedSocial.Limits.standard.byName && limits.count == 20)

        // Every word of every insert, the first kind given winning as `on conflict do nothing` has it, then the one change of kind.
        var kinds: [String: String] = [:]
        for part in sql.components(separatedBy: "insert into private.banned_words (word, kind) values").dropFirst() {
            for match in (part.components(separatedBy: ";").first ?? "").matches(of: /\('([a-z0-9]+)',\s*'([a-z]+)'\)/) {
                kinds[String(match.1)] = kinds[String(match.1)] ?? String(match.2)
            }
        }
        for match in sql.matches(of: /update private\.banned_words set kind = '([a-z]+)' where word = '([a-z0-9]+)'/) {
            kinds[String(match.2)] = String(match.1)
        }
        func words(_ kind: String) -> Set<String> { Set(kinds.filter { $0.value == kind }.keys) }
        #expect(words("reserved") == ScriptedSocial.reservedWords)
        #expect(words("exact") == ScriptedSocial.exactWords)
        #expect(words("blocked") == ScriptedSocial.blockedWords)
        #expect(words("allowed") == ScriptedSocial.allowedWords)
        #expect(words("whole") == ScriptedSocial.wholeWords)
        #expect(Set(kinds.values) == ["reserved", "exact", "blocked", "allowed", "whole"])

        // Text is folded the same way before it is looked at.
        #expect(sql.contains("'ABCDEFGHIJKLMNOPQRSTUVWXYZ0134578@$!'") && sql.contains("'abcdefghijklmnopqrstuvwxyz' || 'o' || one || 'eastbasi'"))
        #expect(sql.contains("'[^a-z]', '', 'g'"))
        #expect(ScriptedSocial.fold("D4!J1N_0ff1c!al 578 ÀB", one: "i") == "daijinofficialstbb")
        #expect(ScriptedSocial.fold("he1p", one: "l") == "help")

        // And read plainly before that, with the same letters taken for the same Latin ones.
        #expect(sql.contains("'\(ScriptedSocial.lookAlikes)',") && sql.contains("'\(ScriptedSocial.lookedLike)'"))
        #expect(ScriptedSocial.lookAlikes.unicodeScalars.count == ScriptedSocial.lookedLike.unicodeScalars.count)
        #expect(Set(ScriptedSocial.lookAlikes.unicodeScalars).count == ScriptedSocial.lookAlikes.unicodeScalars.count)
        #expect(sql.contains("normalize(coalesce(value, ''), nfkd)") && sql.contains("'[^a-z0-9@$!]+'"))

        // The waits and distances.
        #expect(ScriptedSocial.visibilityDelay == 7_200)
        #expect(sql.contains("new.visible_at := greatest(new.visited_at, new.created_at, new.photo_changed_at) + interval '2 hours'"))
        #expect(sql.contains("statement_timestamp() - interval '2 hours'"))
        #expect(ScriptedSocial.oldEnough == 86_400 && sql.contains("when gone_of is null and new.visited_at < new.created_at - interval '24 hours' then new.created_at"))
        for type in ["visit", "profile", "note", "reply", "plan_line"] { #expect(SocialReport.TargetType(rawValue: type) != nil && sql.contains("'\(type)'")) }
        #expect(sql.contains("check (char_length(place_label) between 1 and \(VisitUpload.labelLimit))"))
        #expect(SocialSync.fullReadAfter < Double(ScriptedSocial.Limits.standard.tombstoneDays) * 86_400)
    }

    @Test("Every function the phone calls exists in the migrations with exactly the argument names the phone sends")
    func argumentsMatchTheSQL() throws {
        let sql = try Self.sql()
        let sent: [(SupabaseRows.Function, any Encodable)] = [
            (.upsertPlace, SupabaseRows.PlaceArguments(PlaceReference(Spots.kiosk))),
            (.handleStatus, SupabaseRows.WantedHandle("ba")),
            (.findProfiles, SupabaseRows.HandlePrefix("ba")),
            (.invitedProfile, SupabaseRows.InvitedHandle("bala_t")),
            (.requestFriend, SupabaseRows.Target(bala)),
            (.blockUser, SupabaseRows.Target(bala)),
            (.unblockUser, SupabaseRows.Target(bala)),
            (.acceptFriend, SupabaseRows.Other(bala)),
            (.removeFriend, SupabaseRows.Other(bala)),
            (.report, SupabaseRows.ReportArguments(.visit(visitID, reason: "Not a place"))),
            (.changesSince, SupabaseRows.ChangesArguments(after: SocialCursor(at: "1", id: "2"), limit: 200)),
            (.savePlan, SupabaseRows.PlanArguments(plan, placeIDs: [placeID, placeID])),
            (.answerPlan, SupabaseRows.AnswerArguments(plan.id, .out, votes: [])),
            (.settlePlan, SupabaseRows.SettleArguments(plan.id, plan.options[0].id)),
            (.cancelPlan, SupabaseRows.PlanArgument(plan.id)),
            (.leavePlan, SupabaseRows.PlanArgument(plan.id)),
            (.leaveNote, SupabaseRows.NoteArguments(note, placeID: placeID)),
            (.openNote, SupabaseRows.NoteArgument(note.id)),
            (.thankNote, SupabaseRows.NoteArgument(note.id)),
            (.removeNote, SupabaseRows.NoteArgument(note.id)),
            (.sendReply, SupabaseRows.ReplyArguments(reply)),
            (.removeReply, SupabaseRows.ReplyArgument(reply.id)),
            (.setFavourites, SupabaseRows.FavouritesArguments([corner], placeIDs: [placeID])),
            (.sayInPlan, SupabaseRows.PlanLineArguments(line)),
            (.removePlanLine, SupabaseRows.PlanLineArgument(line.id)),
            (.agree, SupabaseRows.AgreeArguments(1)),
            (.saveVisit, SupabaseRows.VisitWrite(upload, placeID: placeID)),
            (.setCloseFriend, SupabaseRows.CloseArguments(bala, true)),
        ]
        for (function, value) in sent {
            let keys = Set(try #require(try object(value).allKeys as? [String]))
            #expect(keys == Set(try Self.arguments(of: function.rawValue, in: sql)), "\(function.rawValue)")
        }
        #expect(try Self.arguments(of: SupabaseRows.Function.blockedProfiles.rawValue, in: sql).isEmpty)
        #expect(try Self.arguments(of: SupabaseRows.Function.together.rawValue, in: sql).isEmpty)
        #expect(try Self.arguments(of: SupabaseRows.Function.exportMe.rawValue, in: sql).isEmpty)
        #expect(Set(sent.map(\.0)).union([.blockedProfiles, .together, .exportMe]) == Set(SupabaseRows.Function.allCases))
        // And a signed-in user is allowed to call each of them.
        let grants = sql.components(separatedBy: "grant execute on function").dropFirst()
            .compactMap { $0.components(separatedBy: ";").first }.filter { $0.contains("to authenticated") }.joined()
        for function in SupabaseRows.Function.allCases {
            #expect(grants.contains("public.\(function.rawValue)("), "\(function.rawValue)")
        }
    }

    @Test("Every column the phone writes is one the migrations let a signed-in user write")
    func columnsMatchTheSQL() throws {
        let sql = try Self.sql()
        func keys(_ value: some Encodable) throws -> Set<String> { Set(try #require(try object(value).allKeys as? [String])) }

        let draft = ProfileDraft(handle: "asha_t", displayName: "Asha", about: "Coffee first", adultConfirmedAt: Fixture.now, consentAt: Fixture.now)
        let profile = try keys(SupabaseRows.ProfileWrite(draft, userID: asha))
        #expect(profile.isSubset(of: try Self.granted("insert", on: "profiles", in: sql)))
        #expect(profile.isSubset(of: try Self.granted("update", on: "profiles", in: sql)))
        #expect(try keys(SupabaseRows.AvatarWrite(nil)).isSubset(of: try Self.granted("update", on: "profiles", in: sql)))
        #expect(try keys(SupabaseRows.FindableWrite(true)) == ["findable"])
        #expect(profile.union(["avatar_path", "findable"]) == (try Self.granted("insert", on: "profiles", in: sql)))
        #expect(profile.union(["avatar_path", "findable"]) == (try Self.granted("update", on: "profiles", in: sql)))

        // `save_visit` writes as the user, so it can write no more than the user may.
        let visit = Set(try #require(try row(SupabaseRows.VisitWrite(upload, placeID: placeID)).allKeys as? [String]))
        let saving = try #require(sql.components(separatedBy: "function public.save_visit(").last?.components(separatedBy: "\n$$;").first)
        for key in visit { #expect(saving.contains("p_visit ->> '\(key)'"), "save_visit never reads \(key)") }
        #expect(!saving.contains("security definer"))
        #expect(visit.union(["user_id", "deleted_at", "audience"]) == (try Self.granted("insert", on: "visits", in: sql)))
        #expect(visit.union(["user_id", "deleted_at", "audience"]) == (try Self.granted("update", on: "visits", in: sql)))
        // Counted by the server, and read by the user of their own row.
        #expect(sql.contains("alter table public.profiles add column consent_version integer") && SupabaseRows.ownProfileColumns.contains("consent_version"))
        #expect(sql.contains("raise exception 'visit_changed'"))
        let choices = try keys(SupabaseRows.NoticeWrite(PushChoices(), silent: [], userID: asha))
        #expect(choices == (try Self.granted("insert", on: "notice_choices", in: sql)))
        #expect(choices == (try Self.granted("update", on: "notice_choices", in: sql)))
        #expect(sql.contains("char_length(about) <= \(SocialProfile.aboutLimit)"))
        #expect(try keys(SupabaseRows.VisitRemoval(upload, userID: asha, at: Fixture.now)).isSubset(of: try Self.granted("update", on: "visits", in: sql)))

        #expect(try keys(SupabaseRows.ReactionWrite(ReactionChange(visitID: visitID), userID: asha)) == (try Self.granted("insert", on: "reactions", in: sql)))
        let registration = PushRegistration(deviceID: "device-0001", token: Data(repeating: 1, count: 32), environment: .sandbox)
        let token = try keys(SupabaseRows.PushTokenWrite(registration, userID: asha))
        #expect(token == (try Self.granted("insert", on: "push_tokens", in: sql)))
        #expect(token == (try Self.granted("update", on: "push_tokens", in: sql)))

        // What an upsert is matched on is the table's own key.
        #expect(sql.contains("id uuid primary key references auth.users (id)") && sql.contains("id uuid primary key,"))
        #expect(sql.contains("primary key (visit_id, user_id, kind)") && sql.contains("primary key (user_id, device_id)"))
        #expect(SupabaseRows.Table.reactions.conflictColumns == "visit_id,user_id,kind" && SupabaseRows.Table.pushTokens.conflictColumns == "user_id,device_id")
        for table in SupabaseRows.Table.allCases {
            #expect(sql.contains("create table public.\(table.rawValue) ("), "\(table.rawValue)")
        }
    }

    @Test("Every key the phone reads is one the migrations write, and the bucket is the one they make")
    func answersMatchTheSQL() throws {
        let sql = try Self.sql()
        let sync = try #require(sql.components(separatedBy: "function public.changes_since(").last)
        let page = try #require(try JSONSerialization.jsonObject(with: Data(Self.page.utf8)) as? [String: Any])
        for key in Self.keys(in: page) {
            #expect(sync.contains("'\(key)'"), "changes_since never writes \(key)")
        }
        #expect(try Self.resultColumns(of: "find_profiles", in: sql) == Set(SupabaseRows.profileColumns.split(separator: ",").map(String.init)))
        #expect(try Self.resultColumns(of: "invited_profile", in: sql) == Self.resultColumns(of: "find_profiles", in: sql))
        #expect(try Self.resultColumns(of: "blocked_profiles", in: sql) == ["id", "handle", "display_name", "blocked_at"])
        #expect(sql.contains("values ('\(SupabaseRows.bucket)', '\(SupabaseRows.bucket)', false, \(SocialPaths.photoByteLimit), array['\(SupabaseRows.photoContentType)'])"))
        // The server's limits are the ones the phone counts to.
        #expect(sql.contains("check (char_length(note) <= \(VisitUpload.noteLimit))"))
        #expect(sql.contains("char_length(name) between 1 and \(PlaceReference.nameLimit)"))
        #expect(sql.contains("char_length(reason) between 1 and \(SocialReport.reasonLimit)"))

        // The two functions outside the database take the bodies the phone sends.
        let functions = Self.backend.appending(path: "functions")
        let appleToken = try String(contentsOf: functions.appending(path: "\(SupabaseRows.EdgeFunction.appleToken.rawValue)/handler.ts"), encoding: .utf8)
        #expect(appleToken.contains("authorization_code?: unknown"))
        let deleteAccount = try String(contentsOf: functions.appending(path: "\(SupabaseRows.EdgeFunction.deleteAccount.rawValue)/index.ts"), encoding: .utf8)
        #expect(deleteAccount.contains("?.confirm !== 'delete'"))
        let handler = try String(contentsOf: functions.appending(path: "\(SupabaseRows.EdgeFunction.deleteAccount.rawValue)/handler.ts"), encoding: .utf8)
        for outcome in [AppleOutcome.revoked, .noToken, .notConfigured, .failed] { #expect(handler.contains("'\(outcome.rawValue)'"), "\(outcome)") }
    }

    // MARK: - Sign in with Apple

    private func token(claims: String) -> String {
        func part(_ text: String) -> String {
            Data(text.utf8).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
        }
        return "\(part("{\"alg\":\"RS256\",\"kid\":\"made-up\"}")).\(part(claims)).made-up-signature"
    }

    @Test("An identity token that carries an email address is noticed, so it is never passed on")
    func emailInTheToken() {
        let plain = "{\"iss\":\"https://appleid.apple.com\",\"aud\":\"com.example.app\",\"sub\":\"000123.made-up\",\"nonce\":\"abc\"}"
        #expect(!AppleCredential(identityToken: token(claims: plain), nonce: "n").identityTokenCarriesEmail)
        let withEmail = "{\"iss\":\"https://appleid.apple.com\",\"sub\":\"000123.made-up\",\"email\":\"someone@privaterelay.example\",\"email_verified\":true}"
        #expect(AppleCredential(identityToken: token(claims: withEmail), nonce: "n").identityTokenCarriesEmail)
        // Odd lengths of the middle part, which need padding put back, are read too.
        for filler in ["", "a", "ab", "abc"] {
            let padded = "{\"sub\":\"\(filler)\",\"email\":\"x@example.test\"}"
            #expect(AppleCredential(identityToken: token(claims: padded), nonce: "n").identityTokenCarriesEmail)
        }
        #expect(!AppleCredential(identityToken: token(claims: "{\"sub\":\"1\",\"email\":\"\"}"), nonce: "n").identityTokenCarriesEmail)
        #expect(!AppleCredential(identityToken: "not a token", nonce: "n").identityTokenCarriesEmail)
        #expect(!AppleCredential(identityToken: "", nonce: "n").identityTokenCarriesEmail)
    }

    // MARK: - What went wrong

    @Test("The server's codes become the few things the app can act on", arguments: [
        ("28000", SocialError.signedOut),  // not_signed_in
        ("PGRST301", .signedOut),  // the session's token is no longer taken
        ("42501", .refused),  // profile_required, or a row rule
        ("23514", .refused),  // handle_not_allowed, note_not_allowed, visited_at_in_future, a shape check
        ("22023", .refused),  // cannot_friend_self, reason_required, unknown_provider, a name sent with a starter or Apple place
        ("54000", .tooMany),  // too_many_today
        ("23503", .refused),
        ("PGRST202", .refused),  // no such function: the migrations aren't applied
        ("P0002", .notFound),  // profile_not_found, request_not_found, target_not_found
        ("PGRST116", .notFound),
        ("23505", .conflict),  // a handle someone has
        ("57014", .offline),  // the statement took too long
        ("53300", .offline),
        ("08006", .offline),
        ("40001", .offline),
        ("PGRST002", .offline),
        ("", .offline),
    ])
    func databaseCodes(code: String, expected: SocialError) {
        #expect(SupabaseFailure.database(code: code) == expected)
    }

    @Test("A paw on a visit that is gone, hidden or no longer this user's to see is not found; other statuses and words map plainly")
    func otherFailures() {
        #expect(SupabaseFailure.database(code: nil) == .offline)
        #expect(SupabaseFailure.paw(code: "42501") == .notFound)
        // What a wait is for is said beside the code. Any other word there is a day's limit.
        #expect(SupabaseFailure.database(code: "54000", message: "asked_recently") == .askedRecently)
        #expect(SupabaseFailure.database(code: "54000", message: "handle_changed_recently") == .refused)
        #expect(SupabaseFailure.database(code: "54000", message: "too_many_today") == .tooMany)
        #expect(SupabaseFailure.database(code: "23514", message: "asked_recently") == .refused)
        // Another phone had the last word on who sees a visit. It goes by the word: the code says nothing,
        // and 40001 beside anything else is still a server that is busy.
        #expect(SupabaseFailure.visit(code: "P0001", message: "visit_changed") == .visitChanged)
        #expect(SupabaseFailure.database(code: "P0001", message: "visit_changed") == .visitChanged)
        #expect(SupabaseFailure.visit(code: "40001", message: "could not serialize access") == .offline)
        // A day's limit is over tomorrow, a word that isn't allowed never.
        #expect(SupabaseFailure.visit(code: "54000") == .tooMany && SupabaseFailure.visit(code: "23514") == .refused)
        #expect(SupabaseFailure.visit(code: "57014") == .offline && SupabaseFailure.visit(code: nil) == .offline)
        #expect(SupabaseFailure.paw(code: "23503") == .refused && SupabaseFailure.paw(code: "28000") == .signedOut)

        #expect(SupabaseFailure.status(401) == .signedOut && SupabaseFailure.status(403) == .refused && SupabaseFailure.status(404) == .notFound)
        #expect(SupabaseFailure.status(409) == .conflict && SupabaseFailure.status(413) == .refused && SupabaseFailure.status(429) == .offline)
        #expect(SupabaseFailure.status(500) == .offline && SupabaseFailure.status(503) == .offline && SupabaseFailure.status(302) == .offline)

        // Storage: a file already there, one that isn't, one too large, one outside the user's folder.
        #expect(SupabaseFailure.storage(status: "409", word: "Duplicate") == .conflict)
        #expect(SupabaseFailure.storage(status: "400", word: "Duplicate") == .conflict)
        #expect(SupabaseFailure.storage(status: "404", word: "not_found") == .notFound)
        #expect(SupabaseFailure.storage(status: "413", word: "Payload too large") == .refused)
        #expect(SupabaseFailure.storage(status: "403", word: "Unauthorized") == .refused)
        #expect(SupabaseFailure.storage(status: nil, word: nil) == .offline && SupabaseFailure.storage(status: "500", word: "Internal") == .offline)

        // Auth: a token Apple or the server won't take is a refusal while signing in, the end of the session afterwards.
        #expect(SupabaseFailure.auth(code: "bad_jwt", status: 400, signingIn: true) == .refused)
        #expect(SupabaseFailure.auth(code: "provider_email_needs_verification", status: 422, signingIn: true) == .refused)
        #expect(SupabaseFailure.auth(code: "unexpected_failure", status: 502, signingIn: true) == .offline)
        #expect(SupabaseFailure.auth(code: "over_request_rate_limit", status: 429, signingIn: true) == .offline)
        #expect(SupabaseFailure.auth(code: "refresh_token_not_found", status: 400, signingIn: false) == .signedOut)
        #expect(SupabaseFailure.auth(code: "session_not_found", status: 403, signingIn: false) == .signedOut)
        #expect(SupabaseFailure.auth(code: "user_banned", status: 403, signingIn: false) == .signedOut)
        #expect(SupabaseFailure.auth(code: nil, status: 500, signingIn: false) == .offline)
        #expect(SupabaseFailure.auth(code: "validation_failed", status: 422, signingIn: false) == .refused)
    }
}
