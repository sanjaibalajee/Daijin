import Foundation
import Testing
@testable import DaijinCore

@Suite("The week's photos on one sheet")
struct WeekSheetTests {
    // 13 December 2026 is a Sunday.
    private static let week = DateInterval(start: Fixture.date(7, 0), end: Fixture.date(14, 0))

    @Test("Offered from Sunday at five to the end of Monday, whatever day the calendar's week starts on", arguments: [1, 2, 7])
    func offered(_ firstWeekday: Int) {
        var calendar = Fixture.calendar
        calendar.firstWeekday = firstWeekday
        for moment in [Fixture.date(13, 17), Fixture.date(13, 23, 59), Fixture.date(14, 0), Fixture.date(14, 23, 59)] {
            #expect(WeekSheet.offered(on: moment, calendar: calendar) == Self.week)
        }
        for moment in [Fixture.date(13, 16, 59), Fixture.date(15, 0), Fixture.date(12, 20), Fixture.date(17, 9)] {
            #expect(WeekSheet.offered(on: moment, calendar: calendar) == nil)
        }
    }

    private func visit(_ id: String, _ date: Date, photo: Bool = true, onlyMe: Bool = false, at place: Place? = Spots.kiosk) -> Visit {
        Visit(id: .init(id), placeID: place?.id, startedAt: date, origin: .photo, audience: onlyMe ? .onlyMe : .friends, moment: photo ? Spots.photo(id, at: date) : nil, createdAt: date)
    }

    private func sheet(_ visits: [Visit]) -> WeekSheet? { WeekSheet(interval: Self.week, visits: visits, places: [Spots.kiosk]) }

    @Test("Three photos make a sheet, two make nothing, and a visit without one isn't counted")
    func fewest() {
        let two = [visit("b", Fixture.date(9)), visit("a", Fixture.date(7, 0)), visit("bare", Fixture.date(10), photo: false), visit("after", Fixture.date(14, 0))]
        #expect(sheet(two) == nil)
        var gone = visit("gone", Fixture.date(11))
        gone.deletedAt = Fixture.now
        #expect(sheet(two + [gone]) == nil)
        let full = sheet(two + [visit("c", Fixture.date(13, 23), at: nil)])
        #expect(full?.items.map(\.id.rawValue) == ["a", "b", "c"] && full?.items.map(\.place) == ["Kaapi Kiosk", "Kaapi Kiosk", nil])
    }

    @Test("“Only me” is on the user's own sheet and off the shared one until put back")
    func onlyMe() throws {
        let sheet = try #require(sheet([visit("a", Fixture.date(8)), visit("b", Fixture.date(9), onlyMe: true), visit("c", Fixture.date(10)), visit("d", Fixture.date(11), onlyMe: true)]))
        #expect(sheet.items.count == 4 && sheet.held.map(\.id.rawValue) == ["b", "d"])
        #expect(sheet.shared(puttingBack: []).map(\.id.rawValue) == ["a", "c"])
        #expect(sheet.shared(puttingBack: [.init("b"), .init("elsewhere")]).map(\.id.rawValue) == ["a", "b", "c"])
    }
}
