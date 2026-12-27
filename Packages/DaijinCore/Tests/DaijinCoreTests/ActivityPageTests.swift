import Foundation
import GRDB
import Testing
@testable import DaijinCore

@Suite("Reading a long ledger a part at a time")
struct ActivityPageTests {
    private let calendar = Fixture.calendar

    private func allPages(_ store: LedgerStore, _ filter: LedgerFilter = .everything) async throws -> [ActivitySummary] {
        var pages = [try await store.activityPage(matching: filter, calendar: calendar)]
        while let end = pages.last?.continuesBefore, pages.count < 10 {
            pages.append(try await store.activityPage(matching: filter, before: end, calendar: calendar))
        }
        return pages
    }

    @Test("Pages hold whole days, together everything, and each the total of all of them")
    func pages() async throws {
        let store = try await LedgerStore.fixture()
        // The first page goes back 90 days from 16 December, to 18 September.
        let dates = [
            Fixture.date(16, 9), Fixture.date(16, 10), Fixture.date(17, month: 10), Fixture.date(18, 0, month: 9), Fixture.date(18, 20, month: 9),
            Fixture.date(17, 23, 59, month: 9), Fixture.date(10, month: 4),
        ]
        for (index, date) in dates.enumerated() { try await store.add(paise: Int64(100 + index), at: date) }
        try await store.add(.cardRepayment, paise: 1_000_00, counterpart: Fixture.bank.id, at: Fixture.date(17, month: 10))

        let all = try await store.activity(matching: .everything, calendar: calendar), pages = try await allPages(store)
        #expect(pages.map(\.rowCount) == [6, 1, 1])
        #expect(pages[0].continuesBefore == Fixture.date(18, 0, month: 9))
        #expect(pages.flatMap(\.days) == all.days)
        #expect(pages.allSatisfy { $0.total == all.total })
        #expect(pages[0].days.first?.total.confirmed == .inr(paise: 201))
    }

    @Test("A filter's own dates and words still hold on a page")
    func filtered() async throws {
        let store = try await LedgerStore.fixture()
        for month in [12, 11, 6] { try await store.add(paise: 100_00, merchant: "Tea stall", at: Fixture.date(10, month: month)) }
        let november = LedgerFilter(interval: SpendingPeriod(.month, containing: Fixture.date(10, month: 11), calendar: calendar).interval)
        for filter in [november, LedgerFilter(searchText: "tea")] {
            let all = try await store.activity(matching: filter, calendar: calendar), pages = try await allPages(store, filter)
            #expect(pages.flatMap(\.days) == all.days && pages[0].total == all.total)
        }
        #expect(try await allPages(store, november).count == 1)
        let nothing = try await store.activityPage(matching: LedgerFilter(searchText: "nowhere"), calendar: calendar)
        #expect(nothing.isEmpty && nothing.continuesBefore == nil)
    }

    @Test("A row says its sources and other side, among few entries and among many", arguments: [0, 600])
    func rowDetails(others: Int) async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(.ownTransfer, paise: 1_000_00, account: Fixture.bank.id, counterpart: Account.defaultCashID)
        try await store.writer.write { db in
            for index in 0..<others {
                try LedgerEntry(
                    accountID: Fixture.card.id, kind: .purchase, lifecycle: .confirmed, amount: .inr(paise: -100), merchantName: "Shop \(index)",
                    merchantKey: "shop \(index)", paymentMethod: .card, occurredAt: Fixture.date(14), createdAt: Fixture.now
                ).insert(db)
            }
        }
        let rows = try await store.activity(matching: .everything, calendar: calendar).days.flatMap(\.rows)
        #expect(rows.count == others + 1)
        let transfer = try #require(rows.first { $0.id == id })
        #expect(transfer.sources == [.manual] && transfer.counterpart?.id == Account.defaultCashID)
    }

    @Test("Past spending is read again after every write, and further back when asked")
    func pastLines() async throws {
        let store = try await LedgerStore.fixture()
        func count(from start: Date) async throws -> Int {
            try await store.writer.read { db in try store.pastLines(db, in: DateInterval(start: start, end: Fixture.now)).count }
        }
        try await store.add(paise: 100_00, at: Fixture.date(10, month: 1))
        #expect(try await count(from: Fixture.date(1)) == 0)
        try await store.add(paise: 100_00, at: Fixture.date(10))
        #expect(try await count(from: Fixture.date(1)) == 1)
        #expect(try await count(from: Fixture.date(1, month: 1)) == 2)
        #expect(try await count(from: Fixture.date(1)) == 1)
    }
}
