import Foundation
import Testing
@testable import DaijinCore

@Suite("Changing a visit and a place, and the words on a picture to share")
struct JournalEditTests {
    // MARK: - A visit's time

    @Test("A visit's time can be put right, never into the future, and the photo keeps its own")
    func time() async throws {
        let journal = try await JournalStore.fixture()
        let photo = Spots.photo(at: Fixture.date(15, 13))
        let visit = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15, 13), origin: .photo, moment: photo, now: Fixture.now)
        #expect(try await journal.setStart(Fixture.date(14, 20), for: visit.id, latest: Fixture.now).startedAt == Fixture.date(14, 20))
        #expect(try await journal.setStart(Fixture.date(20), for: visit.id, latest: Fixture.now).startedAt == Fixture.now)
        #expect(try await journal.visit(visit.id)?.moment?.takenAt == photo.takenAt)
        _ = try await journal.deleteVisit(visit.id)
        await #expect(throws: JournalError.visitNotFound) { try await journal.setStart(Fixture.date(14), for: visit.id) }
    }

    @Test("Only a visit of today without a photo may still get one")
    func photoToday() {
        func visit(_ date: Date, photo: Bool = false) -> Visit {
            Visit(placeID: nil, startedAt: date, origin: .payment, audience: .onlyMe, moment: photo ? Spots.photo() : nil, createdAt: date)
        }
        func can(_ visit: Visit) -> Bool { visit.canStillBePhotographed(on: Fixture.now, calendar: Fixture.calendar) }
        #expect(can(visit(Fixture.date(16, 0))) && can(visit(Fixture.now)))
        #expect(!can(visit(Fixture.date(15, 23, 59))) && !can(visit(Fixture.date(16, 19))) && !can(visit(Fixture.date(16, 9), photo: true)))
        var deleted = visit(Fixture.date(16, 9))
        deleted.deletedAt = Fixture.now
        #expect(!can(deleted))
    }

    @Test("A photo goes to the visit of today that has none, and to no other")
    func addPhoto() async throws {
        let journal = try await JournalStore.fixture()
        let today = try await journal.addVisit(at: nil, startedAt: Fixture.date(16, 9), origin: .payment)
        let before = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(15, 9), origin: .payment)
        let photo = Spots.photo(at: Fixture.now)
        func add(to id: Visit.ID) async throws -> Visit {
            try await journal.addPhoto(photo, to: id, at: Spots.kiosk.id, note: " Chai ", calendar: Fixture.calendar, now: Fixture.now)
        }
        let kept = try await add(to: today.id)
        #expect(kept.moment == photo && kept.note == "Chai" && kept.placeID == Spots.kiosk.id && kept.audience == .friends)
        #expect(kept.startedAt == today.startedAt && kept.id == today.id)
        #expect(try await journal.visits().count == 2)
        // It has one now, and yesterday is over.
        await #expect(throws: JournalError.visitNotFound) { try await add(to: today.id) }
        await #expect(throws: JournalError.visitNotFound) { try await add(to: before.id) }
        #expect(try await journal.visit(before.id)?.moment == nil)
    }

    // MARK: - A place

    @Test("An added place takes another name, kind and spot, and its visits follow the kind unless the user chose")
    func change() async throws {
        let journal = try await JournalStore.fixture()
        let follows = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(3), origin: .photo)
        let chosen = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(4), origin: .photo, audience: .friends)
        var place = Spots.kiosk
        place.name = "Kaapi Corner"
        place.category = .bar
        place.coordinate = Spots.garage.coordinate
        place.neighbourhood = "Indiranagar"
        let changed = try await journal.changePlace(place)
        #expect(changed.name == "Kaapi Corner" && changed.city == .bengaluru && changed.createdAt == Spots.kiosk.createdAt)
        #expect(try await journal.place(place.id) == changed)
        #expect(try await journal.visit(follows.id)?.audience == .onlyMe)
        #expect(try await journal.visit(chosen.id)?.audience == .friends)
    }

    @Test("Photos taken while a place was of a private kind stay private when it becomes a café, and the next one doesn't")
    func widerKind() async throws {
        let journal = try await JournalStore.fixture()
        var place = Spots.kiosk
        place.category = .other
        try await journal.changePlace(place)
        let before = try await journal.addVisit(at: place.id, startedAt: Fixture.date(3), origin: .photo, moment: Spots.photo())
        #expect(before.audience == .onlyMe)
        place.category = .cafe
        let cafe = try await journal.changePlace(place)
        let kept = try #require(try await journal.visit(before.id))
        #expect(SharePolicy.audience(of: kept, at: cafe) == .onlyMe)
        let next = try await journal.addVisit(at: place.id, startedAt: Fixture.date(4), origin: .photo, moment: Spots.photo("p2"))
        #expect(next.audience == .friends)
    }

    @Test("A starter place isn't the user's to change or remove, nor is one that isn't there")
    func starters() async throws {
        let journal = try await JournalStore.fixture()
        let seed = SeedPlace(id: "che_1", name: "Lake View", category: .cafe, coordinate: Spots.mylapore, city: .chennai).place(now: Fixture.now)
        try await journal.upsertPlace(seed)
        #expect(!seed.isAddedByUser && Spots.kiosk.isAddedByUser)
        await #expect(throws: JournalError.placeNotFound) { try await journal.changePlace(seed) }
        await #expect(throws: JournalError.placeNotFound) { try await journal.removePlace(seed.id) }
        await #expect(throws: JournalError.placeNotFound) { try await journal.removePlace(.init("nowhere")) }
    }

    @Test("Removing a place keeps its visits, as the user's own, and forgets the rest")
    func remove() async throws {
        let journal = try await JournalStore.fixture()
        let visit = try await journal.addVisit(at: Spots.kiosk.id, startedAt: Fixture.date(3), note: "Chai", origin: .photo, moment: Spots.photo())
        try await journal.savePlace(Spots.kiosk.id)
        try await journal.rememberShop("kaapi kiosk", at: Spots.kiosk.id)
        #expect(visit.audience == .friends)
        #expect(try await journal.removePlace(Spots.kiosk.id) == 1)

        #expect(try await journal.place(Spots.kiosk.id) == nil)
        #expect(try await journal.savedPlaces().isEmpty)
        #expect(try await journal.rememberedShops().isEmpty)
        let kept = try #require(try await journal.unplacedVisits().first)
        #expect(kept.id == visit.id && kept.note == "Chai" && kept.moment != nil && kept.audience == .onlyMe)
    }

    // MARK: - A picture

    private func picture(_ note: String, area: String? = "Mylapore") -> VisitPicture {
        VisitPicture(
            place: Spots.kiosk, note: note, area: area, startedAt: Fixture.date(15, 13, 42), calendar: Fixture.calendar, locale: Locale(identifier: "en_IN")
        )
    }

    @Test("A picture says the place, what was had, the area and the month, and has no field for anything else")
    func words() throws {
        let picture = picture("Filter coffee, idli")
        #expect(picture.words == ["Kaapi Kiosk", "Filter coffee, idli", "Mylapore", "December 2026"])
        #expect(self.picture("", area: nil).words == ["Kaapi Kiosk", "December 2026"])
        #expect(try AmountWords.keys(of: picture) == ["place", "had", "area", "month"])
    }

    @Test("A price written into the note stays behind", arguments: [
        ("Masala dosa, ₹120", "Masala dosa"), ("Dosa Rs. 1,250, filter coffee", "filter coffee"), ("Thali Rs120", ""), ("Thali 120rs", ""),
        ("Chai 20/-, vada", "vada"), ("Meals for 300 rupees", ""), ("INR 90 tea; bun", "bun"),
        // Numbers and words that are no price.
        ("2 idlis, vada", "2 idlis, vada"), ("7up, fries", "7up, fries"), ("Verse burgers", "Verse burgers"),
    ])
    func prices(_ note: String, _ shown: String) {
        #expect(picture(note).had == shown)
    }
}
