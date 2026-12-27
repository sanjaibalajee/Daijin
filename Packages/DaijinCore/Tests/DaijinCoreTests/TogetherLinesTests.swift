import Foundation
import Testing
@testable import DaijinCore

@Suite("What stands above the feed, on the map and in a reminder")
struct TogetherLinesTests {
    private let t = Fixture.now, calendar = Fixture.calendar
    private let me = SocialProfile(id: .init("me"), handle: "me", displayName: "Me"), asha = SocialProfile(id: .init("a"), handle: "asha", displayName: "Asha")

    private func plan(
        _ id: String, at date: Date, mine: SharedPlan.Answer? = .in, asha answer: SharedPlan.Answer? = .in, places: [Place] = [Spots.kiosk],
        settledOn index: Int? = nil, isCancelled: Bool = false
    ) -> PlanItem {
        let options = places.enumerated().map { PlanItem.Option(id: .init("\(id).\($0.offset)"), spot: TogetherPlace($0.element), voters: [], isVotedByMe: false) }
        return PlanItem(
            id: .init(id), owner: asha, isMine: false, startsAt: date, status: isCancelled ? .cancelled : index == nil ? .open : .settled,
            options: options, settled: index.map { options[$0] },
            people: [.init(profile: asha, answer: answer, askedAt: t), .init(profile: me, answer: mine, askedAt: t)],
            myAnswer: mine, needsAnswer: mine == nil && date > t && !isCancelled, isPast: date <= t, isWaiting: false
        )
    }

    private func note(_ id: String, _ state: NoteItem.State, text: String? = nil, isMine: Bool = false) -> NoteItem {
        NoteItem(id: .init(id), person: asha, isMine: isMine, spot: TogetherPlace(Spots.kiosk), text: text, leftAt: t, state: state, isWaiting: false)
    }

    private func lines(
        requests: Int = 0, plans: [PlanItem] = [], notes: NoteBox = NoteBox(), wants: [SharedWant] = [], read: Set<LeftNote.ID> = []
    ) -> TogetherLines {
        TogetherLines(requests: Array(repeating: FriendRequest(profile: asha, askedAt: t), count: requests), plans: plans, notes: notes, wants: wants, read: read)
    }

    @Test("Where it will be is the settled place, or the only one")
    func place() {
        #expect(plan("p", at: t + 9).place?.spot.name == Spots.kiosk.name)
        #expect(plan("p", at: t + 9, places: [Spots.kiosk, Spots.garage]).place == nil)
        #expect(plan("p", at: t + 9, places: [Spots.kiosk, Spots.garage], settledOn: 1).place?.spot.name == Spots.garage.name)
        #expect(plan("p", at: t + 9, isCancelled: true).place == nil)
    }

    @Test("It is on once the place is known, I am in, and somebody else is too")
    func isOn() {
        #expect(plan("p", at: t + 9).isOn)
        #expect(!plan("p", at: t + 9, mine: .out).isOn && !plan("p", at: t + 9, mine: nil).isOn)
        #expect(!plan("p", at: t + 9, asha: nil).isOn)
        #expect(!plan("p", at: t + 9, places: [Spots.kiosk, Spots.garage]).isOn)
    }

    @Test("The map has the day's next plan, until an hour after its time")
    func today() {
        let lunch = plan("lunch", at: Fixture.date(16, 13)), dinner = plan("dinner", at: Fixture.date(16, 20)), next = plan("next", at: Fixture.date(17, 8))
        func shown(_ now: Date) -> String? { PlanItem.today(among: [next, dinner, lunch], now: now, calendar: calendar)?.id.rawValue }
        #expect(shown(Fixture.date(16, 9)) == "lunch")
        #expect(shown(Fixture.date(16, 13, 59)) == "lunch")
        #expect(shown(Fixture.date(16, 14)) == "dinner")
        #expect(shown(Fixture.date(16, 21)) == nil)
        #expect(shown(Fixture.date(15, 21)) == nil)
    }

    @Test("Reminders are two hours ahead, only for what is on, and gone once called off or moved out of reach")
    func reminders() {
        let all = [
            plan("late", at: t + 86_400), plan("soon", at: t + 3 * 3600), plan("tooSoon", at: t + 2 * 3600), plan("out", at: t + 86_400, mine: .out),
            plan("off", at: t + 86_400, isCancelled: true), plan("open", at: t + 86_400, places: [Spots.kiosk, Spots.garage]),
        ]
        let coming = PlanReminder.coming(from: all, now: t, calendar: calendar)
        #expect(coming.map(\.id.rawValue) == ["soon", "late"])
        #expect(coming.first?.date == t + 3600 && coming.first?.meal == .dinner)
        #expect(PlanReminder.coming(from: (1...12).map { plan("\($0)", at: t + 86_400 * Double($0)) }, now: t, calendar: calendar).count == PlanReminder.most)
    }

    @Test("At most three rows, what waits for an answer first, then one of each kind")
    func order() {
        let waiting = plan("asked", at: t + 5 * 86_400, mine: nil), first = plan("first", at: t + 86_400), second = plan("second", at: t + 2 * 86_400)
        let box = NoteBox(sealed: [note("sealed", .sealed)])
        let want = SharedWant(place: Spots.garage, friends: [asha])
        let full = lines(requests: 2, plans: [waiting, first, second], notes: box, wants: [want])
        #expect(full.shown.map(\.id) == ["request", "plan.asked", "plan.first"] && full.hasMore)
        // Answered, there is room for the others before a second plan.
        let calm = lines(plans: [first, second], notes: box, wants: [want])
        #expect(calm.shown.map(\.id) == ["plan.first", "note.sealed", "want.garage"] && calm.hasMore)
        let one = lines(plans: [first])
        #expect(one.shown.count == 1 && !one.hasMore)
        #expect(lines().shown.isEmpty && !lines().hasMore)
    }

    @Test("What is over, called off or declined isn't above the feed, and can still be found")
    func quiet() {
        let past = lines(plans: [plan("past", at: t - 60)])
        #expect(past.shown.isEmpty && past.hasMore)
        #expect(lines(plans: [plan("off", at: t + 9, isCancelled: true), plan("out", at: t + 9, mine: .out)]).shown.isEmpty)
        // A note the user left is behind "All" only.
        let left = lines(notes: NoteBox(left: [note("mine", .sealed, text: "Hello", isMine: true)]))
        #expect(left.shown.isEmpty && left.hasMore)
    }

    @Test("A note that opened stands there once: not before its words came, and not after it was read")
    func openedNotes() {
        let opened = note("n", .opened, text: "Sit outside")
        #expect(lines(notes: NoteBox(opened: [opened])).shown.map(\.id) == ["note.n"])
        #expect(lines(notes: NoteBox(opened: [opened]), read: [opened.id]).shown.isEmpty)
        #expect(lines(notes: NoteBox(opened: [note("n", .opening)])).shown.isEmpty)
        #expect(lines(notes: NoteBox(opened: [note("n", .thanked, text: "Sit outside")])).shown.isEmpty)
    }

    @Test("A place in a plan is no longer a wish without one")
    func wishes() {
        let want = SharedWant(place: Spots.kiosk, friends: [asha])
        #expect(TogetherLines.open([want], plans: [plan("p", at: t + 9)]).isEmpty)
        #expect(TogetherLines.open([want], plans: [plan("p", at: t - 9), plan("q", at: t + 9, places: [Spots.garage])]) == [want])
    }

    @Test("The visit that came of a plan is at its place, and near its time")
    func evening() {
        let dinner = plan("p", at: Fixture.date(15, 20))
        func visit(_ place: Place, _ date: Date) -> Visit { Visit(placeID: place.id, startedAt: date, origin: .photo, audience: .friends, createdAt: date) }
        let places = [Spots.kiosk, Spots.garage], early = visit(Spots.kiosk, Fixture.date(15, 18)), there = visit(Spots.kiosk, Fixture.date(15, 20, 30))
        #expect(dinner.visit(among: [early, there, visit(Spots.garage, Fixture.date(15, 20))], at: places)?.id == there.id)
        #expect(dinner.visit(among: [visit(Spots.kiosk, Fixture.date(15, 12))], at: places) == nil)
        var gone = there
        gone.deletedAt = t
        #expect(dinner.visit(among: [gone], at: places) == nil)
    }

    @Test("Favourites are picked from where I have been, the most visited first")
    func favourites() {
        let own = [
            OwnPlace(place: Spots.kiosk, visitCount: 2, lastVisitAt: t - 9), OwnPlace(place: Spots.garage, visitCount: 5), OwnPlace(place: Spots.brewery, isWanted: true),
            OwnPlace(place: Spots.tiffin, visitCount: 2, lastVisitAt: t),
        ]
        #expect(OwnPlace.favouriteOrder(own).map(\.place.id) == [Spots.garage.id, Spots.tiffin.id, Spots.kiosk.id])
    }
}
