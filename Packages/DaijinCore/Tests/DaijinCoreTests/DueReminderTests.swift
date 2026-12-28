import Foundation
import Testing
@testable import DaijinCore

/// What iOS would hold.
@MainActor
private final class FakeDues: DueDelivery {
    var allows = true
    var asked = 0
    var notices: [DueNotice] = []

    func requestPermission() async -> Bool { asked += 1; return allows }
    func isDenied() async -> Bool { !allows }
    func clearDelivered() {}
    func replace(with notices: [DueNotice], calendar: Calendar) async {
        await Task.yield()
        self.notices = notices
    }
}

/// "Now" is Wednesday 16 December 2026, 6 in the evening. See `Fixture`.
@MainActor
@Suite("The reminder before a bill is due")
struct DueReminderTests {
    private let calendar = Fixture.calendar
    private let morning = DueReminder(daysBefore: 3, hour: 9, minute: 0)
    private let delivery = FakeDues()
    private let defaults = UserDefaults(suiteName: "due-\(UUID().uuidString)")!

    private func model() -> DueReminderModel { DueReminderModel(defaults: defaults, delivery: delivery) }

    private func card(_ name: String, due day: Int, paid: Int64 = 0) -> CardStanding {
        let account = Account(id: .init(name), name: name, kind: .creditCard, createdAt: Fixture.now)
        let bill = CardBill(id: .init(name), accountID: account.id, totalMinor: 1_000_00, dueAt: Fixture.date(day, 0), state: .confirmed, updatedAt: Fixture.now)
        return CardStanding(account: account, sharing: [], bill: BillStatus(bill: bill, payments: [], paid: .inr(paise: paid)))
    }

    @Test("Off until it is turned on, then once ahead and once on the day, and nothing once it is paid")
    func followsTheBill() async {
        let model = model()
        await model.follow([card("a", due: 22)], now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.isEmpty && delivery.asked == 0)

        await model.turnOn(morning, now: Fixture.now, calendar: calendar)
        #expect(delivery.notices == [DueNotice(date: Fixture.date(19, 9), daysLeft: 3), DueNotice(date: Fixture.date(22, 9), daysLeft: 0)])
        await model.follow([card("a", due: 22, paid: 400_00)], now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.count == 2)
        await model.follow([card("a", due: 22, paid: 1_000_00)], now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.isEmpty)
    }

    @Test("What has passed is left out, and two cards due together are one reminder")
    func severalBills() async {
        let model = model()
        await model.turnOn(morning, now: Fixture.now, calendar: calendar)
        await model.follow([card("late", due: 10), card("soon", due: 18), card("a", due: 25), card("b", due: 25)], now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.map(\.date) == [Fixture.date(18, 9), Fixture.date(22, 9), Fixture.date(25, 9)])
        await model.move(to: DueReminder(daysBefore: 1, hour: 20, minute: 30), now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.map(\.date) == [Fixture.date(17, 20, 30), Fixture.date(18, 20, 30), Fixture.date(24, 20, 30), Fixture.date(25, 20, 30)])
    }

    @Test("The day stays the bank's on an iPhone that counts years another way", arguments: [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura])
    func otherCalendars(identifier: Calendar.Identifier) async {
        var other = Calendar(identifier: identifier)
        other.timeZone = calendar.timeZone
        let model = model()
        await model.turnOn(morning, now: Fixture.now, calendar: other)
        await model.follow([card("a", due: 22)], now: Fixture.now, calendar: other)
        #expect(delivery.notices.map(\.date) == [Fixture.date(19, 9), Fixture.date(22, 9)])
    }

    @Test("It is remembered, waits for permission, and goes when it is turned off or everything is erased")
    func staysAndGoes() async {
        delivery.allows = false
        let model = model()
        await model.turnOn(morning, now: Fixture.now, calendar: calendar)
        #expect(model.isBlocked && model.reminder == nil)
        delivery.allows = true
        await model.recheck(wanting: morning, now: Fixture.now, calendar: calendar)
        #expect(!model.isBlocked && model.reminder == morning && self.model().reminder == morning)

        await model.follow([card("a", due: 22)], now: Fixture.now, calendar: calendar)
        await model.turnOff(now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.isEmpty && self.model().reminder == nil)
        await model.move(to: DueReminder(daysBefore: 1, hour: 8, minute: 0), now: Fixture.now, calendar: calendar)
        #expect(model.reminder == nil)
        await model.turnOn(morning, now: Fixture.now, calendar: calendar)
        #expect(delivery.notices.count == 2)
        await model.forget(calendar: calendar)
        #expect(delivery.notices.isEmpty && self.model().reminder == nil)
    }
}
