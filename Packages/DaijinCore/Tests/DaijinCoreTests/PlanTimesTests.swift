import Foundation
import Testing
@testable import DaijinCore

@Suite("When to meet, and how it is said")
struct PlanTimesTests {
    private let calendar = Fixture.calendar
    /// A Wednesday, six in the evening.
    private let now = Fixture.now
    private var words: PlanWords { PlanWords(now: now, calendar: calendar, locale: Locale(identifier: "en_IN")) }

    @Test("A time says what it is for", arguments: [
        (8, 0, Meal.breakfast), (11, 29, .breakfast), (11, 30, .lunch), (15, 0, .lunch), (17, 0, .coffee), (18, 30, .dinner), (23, 59, .dinner), (1, 0, .dinner),
    ])
    func meals(hour: Int, minute: Int, meal: Meal) {
        #expect(Meal(at: Fixture.date(17, hour, minute), calendar: calendar) == meal)
    }

    @Test("Each meal's own hour is that meal")
    func hours() {
        for meal in Meal.allCases { #expect(Meal(at: Fixture.date(17, meal.hour), calendar: calendar) == meal) }
    }

    @Test("Saturday, unless it is Saturday and too late, and then Sunday")
    func suggested() {
        #expect(PlanTimes.suggested(for: .dinner, now: now, calendar: calendar) == Fixture.date(19, 20))
        #expect(PlanTimes.suggested(for: .dinner, now: Fixture.date(19, 12), calendar: calendar) == Fixture.date(19, 20))
        #expect(PlanTimes.suggested(for: .breakfast, now: Fixture.date(19, 12), calendar: calendar) == Fixture.date(20, 9))
        #expect(PlanTimes.suggested(for: .coffee, now: Fixture.date(20, 12), calendar: calendar) == Fixture.date(26, 17))
    }

    @Test("Each day is offered once, and today only while something can still start")
    func days() {
        #expect(PlanTimes.days(now: now, calendar: calendar).map(\.name) == ["Today", "Tomorrow", "Saturday", "Sunday"])
        // Friday: tomorrow is the Saturday.
        #expect(PlanTimes.days(now: Fixture.date(18), calendar: calendar).map(\.name) == ["Today", "Tomorrow", "Sunday"])
        #expect(PlanTimes.days(now: Fixture.date(20), calendar: calendar).map(\.name) == ["Today", "Tomorrow", "Saturday"])
        #expect(PlanTimes.days(now: Fixture.date(16, 23, 45), calendar: calendar).map(\.name) == ["Tomorrow", "Saturday", "Sunday"])
    }

    @Test("Another day keeps the hour, and never lands in the past")
    func moved() {
        #expect(PlanTimes.moved(Fixture.date(19, 13), to: Fixture.date(20, 0), now: now, calendar: calendar) == Fixture.date(20, 13))
        // One o'clock is over today, so it is dinner.
        #expect(PlanTimes.moved(Fixture.date(19, 13), to: Fixture.date(16, 0), now: now, calendar: calendar) == Fixture.date(16, 20))
        #expect(PlanTimes.moved(Fixture.date(19, 13), to: Fixture.date(16, 0), now: Fixture.date(16, 21, 10), calendar: calendar) == Fixture.date(16, 22))
        #expect(PlanTimes.time(of: .lunch, on: Fixture.date(16, 0), now: now, calendar: calendar) == nil)
    }

    @Test("What is offered is what the server takes")
    func range() {
        let range = PlanTimes.range(now: now)
        #expect(range.lowerBound > now && range.upperBound < now + SharedPlan.furthestAhead)
        #expect(range.contains(PlanTimes.suggested(for: .dinner, now: now, calendar: calendar)))
    }

    @Test("The day in words")
    func titles() {
        #expect(words.title(Fixture.date(16, 20)) == "Dinner tonight")
        #expect(words.title(Fixture.date(16, 18, 15)) == "Coffee today")
        #expect(words.title(Fixture.date(17, 13)) == "Lunch tomorrow")
        #expect(words.title(Fixture.date(19, 17)) == "Coffee on Saturday")
        #expect(words.occasion(Fixture.date(22, 9)) == "breakfast on Tuesday")
        // A week on, the weekday alone would be another day.
        #expect(words.title(Fixture.date(23, 20)) == "Dinner on 23 December")
        #expect(words.title(Fixture.date(15, 20)) == "Dinner yesterday")
    }

    @Test("Who is in, in words that fit one and many")
    func people() {
        #expect(PlanWords.said(.in, ["Asha"], andMe: true) == "You and Asha are in")
        #expect(PlanWords.said(.in, [], andMe: true) == "You are in")
        #expect(PlanWords.said(.in, ["Asha"], andMe: false) == "Asha is in")
        #expect(PlanWords.said(nil, ["Kabir"], andMe: false) == "Kabir hasn’t said")
        #expect(PlanWords.said(nil, ["Kabir", "Meera"], andMe: false) == "Kabir and Meera haven’t said")
        #expect(PlanWords.said(.out, ["Asha", "Kabir", "Meera"], andMe: true) == "You, Asha and 2 more can’t")
        #expect(PlanWords.ask(["Asha", "Kabir"]) == "Ask Asha and Kabir")
        #expect(PlanWords.ask(["Asha", "Kabir", "Meera"]) == "Ask 3 friends")
    }

    @Test("Why a place is proposed")
    func reasons() {
        #expect(PlanWords.why(.bothWant, ["Asha"]) == "You and Asha want to go")
        #expect(PlanWords.why(.theyKeepGoingBack, ["Asha"]) == "Asha keeps going back")
        #expect(PlanWords.why(.newToAll, []) == "You want to go")
        #expect(PlanWords.why(.newToAll, ["Asha", "Kabir"]) == "Asha and Kabir want to go")
        #expect(PlanWords.want(["Asha"], place: "Amethyst") == "You and Asha both want to go to Amethyst")
        #expect(PlanWords.want(["Asha", "Kabir"], place: "Amethyst") == "You, Asha and Kabir all want to go to Amethyst")
    }

    @Test("An invitation says what, when and where, and a map link carries the name and no spot")
    func invitation() {
        let one = words.invitation(Fixture.date(19, 20), at: [.init(name: "Amethyst & Co", area: "Royapettah")])
        let lines = one.components(separatedBy: "\n")
        #expect(lines.count == 3 && lines[0].hasPrefix("Dinner, ") && lines[0].contains("Saturday") && lines[0].contains("19"))
        #expect(lines[1] == "Amethyst & Co, Royapettah")
        // The name's own sign must not start another part of the link.
        #expect(URLComponents(string: lines[2])?.queryItems == [URLQueryItem(name: "q", value: "Amethyst & Co, Royapettah")])
        let several = words.invitation(Fixture.date(19, 20), at: [.init(name: "A"), .init(name: "B", area: "Adyar"), .init(name: "C")])
        #expect(several.components(separatedBy: "\n").dropFirst().joined() == "A, B or C")
    }
}
