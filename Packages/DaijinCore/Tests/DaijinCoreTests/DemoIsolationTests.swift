import Foundation
import Testing
@testable import DaijinCore

@Suite("Demo and personal ledgers stay apart")
struct DemoIsolationTests {
    private let calendar = Fixture.calendar

    private func withVault(_ body: (LedgerVault, URL) async throws -> Void) async throws {
        let directory = URL.temporaryDirectory.appending(path: "daijin-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(try LedgerVault(directory: directory, now: Fixture.now), directory)
    }

    @Test("Clearing the demo leaves the personal ledger byte-for-byte equal")
    func clearingDemo() async throws {
        try await withVault { vault, directory in
            try await vault.personal.saveAccount(Fixture.card)
            try await vault.personal.add(paise: 425_00, merchant: "Swiggy")
            try await vault.personal.setWeeklyLimit(.inr(paise: 3_000_00))
            let before = try await vault.personal.export().contents

            try await vault.loadDemo(now: Fixture.now, calendar: calendar)
            #expect(try await vault.personal.export().contents == before, "Loading the demo adds nothing personal")
            #expect(try await vault.personal.spending().confirmed == .inr(paise: 425_00))

            try await vault.clearDemo()
            #expect(try await vault.demo.entryCount() == 0)
            #expect(try await vault.personal.export().contents == before)

            // And it survives a relaunch.
            let reopened = try LedgerVault(directory: directory)
            #expect(try await reopened.personal.export().contents == before)
        }
    }

    @Test("Erasing the personal ledger leaves the demo alone")
    func erasingPersonal() async throws {
        try await withVault { vault, _ in
            try await vault.loadDemo(now: Fixture.now, calendar: calendar)
            let demo = try await vault.demo.export().contents
            try await vault.personal.add(paise: 10_00, account: Account.defaultCashID)
            try await vault.personal.eraseAllRecords()
            #expect(try await vault.personal.entryCount() == 0)
            #expect(try await vault.personal.accounts().map(\.id) == [Account.defaultCashID])
            #expect(try await vault.demo.export().contents == demo)
        }
    }

    @Test("A demo file cannot be opened as the personal ledger, or seeded into it")
    func wrongKind() async throws {
        try await withVault { vault, directory in
            #expect(vault.demo.kind == .demo)
            #expect(throws: LedgerError.wrongLedgerKind) {
                try LedgerStore(url: directory.appending(path: "demo.sqlite"), kind: .personal)
            }
            await #expect(throws: LedgerError.wrongLedgerKind) {
                try await DemoLedger.seedIfEmpty(vault.personal, now: Fixture.now, calendar: calendar)
            }
        }
    }

    @Test("The demo is the same every time and its totals do not drift")
    func deterministic() async throws {
        let first = try LedgerVault.inMemory(now: Fixture.now)
        let second = try LedgerVault.inMemory(now: Fixture.now)
        try await first.loadDemo(now: Fixture.now, calendar: calendar)
        try await second.loadDemo(now: Fixture.now.addingTimeInterval(3_600), calendar: calendar)
        #expect(try await first.demo.export().entries == second.demo.export().entries)

        let now = try await first.demo.currentDate(wallClock: .distantFuture)
        #expect(now == Fixture.date(11, 20, 30))
        let today = try await first.demo.today(now: now, calendar: calendar)
        #expect(today.total == SpendingTotal(confirmed: .inr(paise: 4_554_68), awaiting: .inr(paise: 5_792_00)))
        #expect(today.change?.category.id == SpendingCategory.foodDelivery)
        #expect(today.change?.difference == .inr(paise: 1_277_50))
        #expect(try await first.demo.reviewItems().map(\.atStake) == [
            .inr(paise: 5_000_00), .inr(paise: 1_250_00), .inr(paise: 965_00), .inr(paise: 480_00),
        ])

        // Every way to pay, both directions and half a year to look back on.
        let month = SpendingPeriod(.month, containing: now, calendar: calendar)
        let history = try await first.demo.history(through: month, calendar: calendar)
        #expect(history.count == 6 && history.allSatisfy { $0.flow.arrived == .inr(paise: 85_000_00) && !$0.flow.spent.confirmed.isZero })
        #expect(history.dropLast().allSatisfy { !$0.flow.cardBills.isZero })
        let before = try await first.demo.spendingReport(for: month.previous(calendar), now: now, calendar: calendar)
        #expect(Set(before.ways.map(\.way)).isSuperset(of: [.creditCard, .debitCard, .upi]))
        #expect(before.budget?.amount == DemoLedger.monthlyBudget)

        // One bill is paid, the other isn't, and every older one was.
        let cards = try await first.demo.cardStandings()
        #expect(cards.map(\.bill?.isPaid) == [true, false])
        #expect(cards.map(\.used) == [.inr(paise: 18_460_00), .inr(paise: 7_420_00)])
        for card in cards {
            let page = try await first.demo.cardReport(for: card.id, now: now, calendar: calendar)
            #expect(page.isStatementCycle && page.earlierBills.count == 2 && page.earlierBills.allSatisfy(\.isPaid))
            #expect(try Money.sum(page.categories.map(\.total.confirmed)) == page.total.confirmed)
        }
    }

    @Test("The demo week is full whichever day it is opened or the week begins", arguments: 14...20, [1, 2, 7])
    func demoAlwaysHasAWeek(day: Int, firstWeekday: Int) async throws {
        var calendar = calendar
        calendar.firstWeekday = firstWeekday
        let vault = try LedgerVault.inMemory()
        try await vault.loadDemo(now: Fixture.date(day, 0, 5), calendar: calendar)
        let now = try await vault.demo.currentDate()
        #expect(now <= Fixture.date(day, 0, 5))
        let today = try await vault.demo.today(now: now, calendar: calendar)
        #expect(today.total.confirmed == .inr(paise: 4_554_68))
    }

    @Test("Purchases typed in the demo can be kept, once, on their real date")
    func keepingTypedEntries() async throws {
        try await withVault { vault, _ in
            try await vault.loadDemo(now: Fixture.now, calendar: calendar)
            let demoNow = try await vault.demo.currentDate()
            let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: demoNow))
            _ = try await vault.demo.add(EntryDraft(
                amount: .inr(paise: 60_00), merchantName: "Real lunch", accountID: Account.defaultCashID,
                paymentMethod: .cash, occurredAt: yesterday
            ), now: Fixture.now)

            // A sample bill marked as paid is about the sample.
            let bill = try #require(try await vault.demo.cardStandings().last?.bill)
            _ = try await vault.demo.add(EntryDraft(
                kind: .cardRepayment, amount: bill.remaining, accountID: try #require(bill.bill.accountID), paymentMethod: .bankTransfer, occurredAt: demoNow
            ), now: Fixture.now)

            #expect(try await vault.entriesAddedInDemo() == 1)
            let bank = try #require(try await vault.demo.accounts().first { $0.kind == .bank })
            let transfer = try await vault.demo.add(EntryDraft(
                kind: .ownTransfer, amount: .inr(paise: 500_00), accountID: bank.id,
                counterpartAccountID: Account.defaultCashID, paymentMethod: .bankTransfer, occurredAt: yesterday
            ), now: Fixture.now)
            #expect(try await vault.entriesAddedInDemo() == 2, "A transfer is one thing to add")
            _ = try await vault.demo.delete(transfer.entryID)
            #expect(try await vault.keepEntriesAddedInDemo(calendar: calendar) == 1)
            #expect(try await vault.keepEntriesAddedInDemo(calendar: calendar) == 0, "Repeating the copy adds nothing")
            try await vault.clearDemo()

            let kept = try await vault.personal.export().entries
            #expect(kept.map(\.merchantName) == ["Real lunch"])
            #expect(kept.first?.occurredAt == Fixture.date(15, 20, 30))
            #expect(try await vault.personal.spending().confirmed == .inr(paise: 60_00))
        }
    }

    @Test("Kept entries land on the matching real day, at the chosen time", arguments: [
        // (added at, days before the demo's today, chosen hour, expected)
        (Fixture.date(21, 9), 0, 8, Fixture.date(21, 8)),
        (Fixture.date(21, 9), 1, 23, Fixture.date(20, 23)),
        // The demo's 20:00 has not happened yet on the real day.
        (Fixture.date(21, 9), 0, 20, Fixture.date(21, 9)),
    ])
    func keptDates(addedAt: Date, daysBack: Int, hour: Int, expected: Date) async throws {
        let vault = try LedgerVault.inMemory(now: Fixture.now)
        try await vault.loadDemo(now: Fixture.now, calendar: calendar)
        let demoToday = try await calendar.startOfDay(for: vault.demo.currentDate())
        let chosen = try #require(calendar.date(byAdding: DateComponents(day: -daysBack, hour: hour), to: demoToday))
        _ = try await vault.demo.add(EntryDraft(
            amount: .inr(paise: 80_00), accountID: Account.defaultCashID, paymentMethod: .cash, occurredAt: chosen
        ), now: addedAt)
        try await vault.keepEntriesAddedInDemo(calendar: calendar)
        #expect(try await vault.personal.export().entries.map(\.occurredAt) == [expected])
    }

    @Test("Kept transfers stay linked, and demo card details stay behind")
    func keepingTransfers() async throws {
        let vault = try LedgerVault.inMemory(now: Fixture.now)
        try await vault.loadDemo(now: Fixture.now, calendar: calendar)
        _ = try await vault.demo.add(EntryDraft(
            kind: .cardRepayment, amount: .inr(paise: 700_00), accountID: DemoLedger.axisCardID,
            counterpartAccountID: DemoLedger.hsbcSavingsID, paymentMethod: .bankTransfer,
            occurredAt: vault.demo.currentDate()
        ), now: Fixture.now)
        #expect(try await vault.keepEntriesAddedInDemo(calendar: calendar) == 2)

        let kept = try await vault.personal.export()
        #expect(kept.links.count == 1)
        #expect(kept.entries.allSatisfy { !$0.isSample })
        #expect(kept.accounts.allSatisfy { $0.lastFour == nil && $0.openingBalanceMinor == 0 })
        #expect(try await vault.personal.spending() == .zero)
    }
}
