import Foundation
import Testing
@testable import DaijinCore

@Suite("Merchant memory and Review")
struct MerchantMemoryTests {
    @Test("A gateway's code in front of a shop doesn't hide the shop")
    func gatewayCodes() {
        #expect(MerchantIdentity(name: "RAZ*SWIGGY").key == MerchantIdentity(name: "Swiggy").key)
        #expect(MerchantIdentity(name: "PHP*Zepto").knownCategoryID == SpendingCategory.groceries)
        // Not a code, and a code alone.
        #expect(MerchantIdentity(name: "ORCHID *LAMP").key == "orchid lamp")
        #expect(!MerchantIdentity(name: "PAY*").key.isEmpty)
    }

    @Test("A known shop is recognized however a bank prints it", arguments: [
        // Cut at 11 characters, with and without a company's name.
        ("ZEPTO MARKE", "zepto", SpendingCategory.groceries),
        ("DISTRICT DI", "district dining", SpendingCategory.cafes),
        ("Blink Comme", "blinkit", SpendingCategory.groceries),
        ("CALIFORNIA ", "california burrito", SpendingCategory.cafes),
        ("INDIGO AIRL", "indigo airlines", SpendingCategory.travel),
        ("SWIGGY INST", "swiggy instamart", SpendingCategory.groceries),
        ("ETERNAL LIM", "eternal", SpendingCategory.foodDelivery),
        ("ASSPL", "amazon", SpendingCategory.shopping),
        // Spaces, web addresses, gateways and more words.
        ("BOOK MY SHOW SMART G", "bookmyshow", SpendingCategory.entertainment),
        ("PAY*BIGTREE ENTERTAINM", "bookmyshow", SpendingCategory.entertainment),
        ("MC DONALDS", "mcdonalds", SpendingCategory.cafes),
        ("7-ELEVEN", "7 eleven", SpendingCategory.groceries),
        ("WWW AMAZON IN", "amazon", SpendingCategory.shopping),
        ("TATA STARBUCKS PRIVATE", "starbucks", SpendingCategory.cafes),
        ("REDBUS INDIA PRIVATE LIMI", "redbus", SpendingCategory.travel),
        ("OPENAI *CHA", "openai", SpendingCategory.bills),
    ])
    func knownShops(name: String, key: String, category: SpendingCategory.ID) {
        let shop = MerchantIdentity(name: name)
        #expect(shop.key == key)
        #expect(shop.knownCategoryID == category)
        #expect(shop.canBeRemembered)
    }

    @Test("A name that could be someone else's isn't taken for a known shop", arguments: [
        "Hyderabad", "Bangalore", "Eternal Beauty", "District", "Supermarket Lane", "Ola", "Ananya Rao", "Amazon Pay", "Sharma Traders",
    ])
    func unknownShops(name: String) {
        let shop = MerchantIdentity(name: name)
        #expect(shop.key == name.lowercased())
        #expect(name == "Supermarket Lane" || shop.knownCategoryID == nil)
    }

    @Test("What a shop calls itself settles the category only when it's certain")
    func tellingWords() {
        #expect(MerchantIdentity(name: "Meera Pharmacy").knownCategoryID == SpendingCategory.health)
        #expect(MerchantIdentity(name: "Meera Pharmacy").key == "meera pharmacy")
        #expect(MerchantIdentity(name: "Orchid Supermarket").knownCategoryID == SpendingCategory.groceries)
        // Two kinds at once, and a word that fits several.
        #expect(MerchantIdentity(name: "Airport Cafe").knownCategoryID == nil)
        let hotel = MerchantIdentity(name: "Hotel Orchid")
        #expect(hotel.knownCategoryID == nil && hotel.suggestedCategoryID == SpendingCategory.travel)
    }

    @Test("The end of PRIVATE LIMITED cut short is not part of a name")
    func cutLegalForm() {
        #expect(MerchantIdentity(name: "ORCHID LAMPS PRIV").key == "orchid lamps")
        #expect(MerchantIdentity(name: "ORCHID LAMPS PRIVATE LIMI").key == "orchid lamps")
        #expect(MerchantIdentity(name: "Cafe Pri").key == "cafe pri")
    }

    @Test("Bank spellings of one shop share a key", arguments: [
        ("SWIGGY*ORDER 88213", "Swiggy"),
        ("Domino's Pizza", "DOMINOS PIZZA PVT LTD"),
        ("Café Noir", "CAFE NOIR 004512"),
    ])
    func normalizes(first: String, second: String) {
        #expect(MerchantIdentity(name: first).key == MerchantIdentity(name: second).key)
    }

    @Test("Different shops keep different keys")
    func distinguishes() {
        #expect(MerchantIdentity(name: "Swiggy Instamart").key != MerchantIdentity(name: "Swiggy").key)
        #expect(MerchantIdentity(name: "Lakshmi Stores").key != MerchantIdentity(name: "Lakshmi Textiles").key)
        #expect(MerchantIdentity(name: "चाय की दुकान").key == "चाय की दुकान")
    }

    @Test("Remember changes exactly the previewed entries, then new ones")
    func remembers() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await store.add(paise: 100_00, merchant: "Sharma Traders")
        let second = try await store.add(paise: 200_00, merchant: "SHARMA TRADERS 99123")
        let chosen = try await store.add(paise: 300_00, merchant: "Sharma Traders", category: SpendingCategory.shopping)
        let unrelated = try await store.add(paise: 400_00, merchant: "Verma Traders")

        let preview = try await store.previewRemembering(SpendingCategory.groceries, from: first)
        #expect(Set(preview.affected.map(\.id)) == [first, second])
        #expect(preview.keptChoices == 1)
        #expect(try await store.merchantRules().isEmpty, "A preview changes nothing")

        let change = try await store.categorize(first, as: SpendingCategory.groceries, scope: .rememberForMerchant)
        #expect(try await store.entry(first).categoryID == SpendingCategory.groceries)
        #expect(try await store.entry(second).categoryID == SpendingCategory.groceries)
        #expect(try await store.entry(chosen).categoryID == SpendingCategory.shopping)
        #expect(try await store.entry(unrelated).categoryID == nil)

        let later = try await store.add(paise: 50_00, merchant: "Sharma Traders")
        #expect(try await store.entry(later).categorySource == .rule)

        try await store.undo(change.undo)
        #expect(try await store.entry(first).categoryID == nil)
        #expect(try await store.entry(second).categoryID == nil)
        #expect(try await store.merchantRules().isEmpty)
        let afterUndo = try await store.add(paise: 50_00, merchant: "Sharma Traders")
        #expect(try await store.entry(afterUndo).categoryID == nil)
    }

    @Test("Just this one leaves the merchant unlearned")
    func justThisOne() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await store.add(paise: 100_00, merchant: "Sharma Traders")
        let second = try await store.add(paise: 200_00, merchant: "Sharma Traders")
        _ = try await store.categorize(first, as: SpendingCategory.groceries, scope: .justThisOne)
        #expect(try await store.entry(second).categoryID == nil)
        #expect(try await store.merchantRules().isEmpty)
        #expect(try await store.detail(for: first).overrides == [.category])
    }

    @Test("A user rule beats what Daijin knows, and undo brings the older rule back")
    func precedence() async throws {
        let store = try await LedgerStore.fixture()
        let first = try await store.add(paise: 100_00, merchant: "Swiggy")
        #expect(try await store.entry(first).categorySource == .alias)
        _ = try await store.categorize(first, as: SpendingCategory.groceries, scope: .rememberForMerchant)
        let change = try await store.categorize(first, as: SpendingCategory.other, scope: .rememberForMerchant)
        #expect(try await store.automaticCategory(forMerchant: "SWIGGY 5512")?.id == SpendingCategory.other)
        try await store.undo(change.undo)
        #expect(try await store.automaticCategory(forMerchant: "Swiggy")?.id == SpendingCategory.groceries)
    }

    @Test("Payment gateways are never remembered as one merchant", arguments: ["RAZORPAY*SHOP", "Paytm", "Amazon Pay"])
    func gateways(name: String) async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(paise: 100_00, merchant: name)
        await #expect(throws: LedgerError.merchantCannotBeRemembered) {
            try await store.categorize(id, as: SpendingCategory.shopping, scope: .rememberForMerchant)
        }
        _ = try await store.categorize(id, as: SpendingCategory.shopping, scope: .justThisOne)
        #expect(try await store.entry(id).categoryID == SpendingCategory.shopping)
    }

    @Test("Payments to people are settled together, all or none, and undone together")
    func settlesPeople() async throws {
        let store = try await LedgerStore.fixture()
        var people: [LedgerEntry.ID] = []
        for (index, name) in ["Ananya", "Ravi", "Meera", "Kiran"].enumerated() {
            people.append(try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -Int64(index + 1) * 100_00), merchant: name, account: Fixture.bank.id))
        }
        let before = try await store.export().entries
        let undo = try await store.settle(Array(people.prefix(3)), asSpending: true, categoryID: SpendingCategory.other)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 600_00), awaiting: .inr(paise: 400_00)))
        #expect(try await store.entry(people[0]).categorySource == .explicit)
        // One of them has been answered already, so none of these change.
        await #expect(throws: LedgerError.unsupportedEdit) { try await store.settle([people[3], people[0]], asSpending: true) }
        #expect(try await store.entry(people[3]).kind == .unresolved)
        try await store.undo(undo)
        #expect(try await store.export().entries == before)

        _ = try await store.settle(people, asSpending: false)
        #expect(try await store.spending() == .zero)
        #expect(try await store.reviewItems().isEmpty)
    }

    @Test("Review puts the most rupees at stake first and empties when resolved")
    func reviewOrder() async throws {
        let store = try await LedgerStore.fixture()
        let small = try await store.add(paise: 90_00, merchant: "Sharma Traders")
        try await store.add(paise: 70_00, merchant: "Sharma Traders")
        let payment = try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -5_000_00), merchant: "Ananya")
        let items = try await store.reviewItems()
        #expect(items.map(\.atStake) == [.inr(paise: 5_000_00), .inr(paise: 160_00)])

        _ = try await store.markAsOwnTransfer(payment)
        _ = try await store.categorize(small, as: SpendingCategory.groceries, scope: .rememberForMerchant)
        #expect(try await store.reviewItems().isEmpty)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 160_00), awaiting: .zero))
    }

    @Test("An unidentified payment counted as spending joins the shared total")
    func paymentBecomesSpending() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), merchant: "Ananya")
        _ = try await store.markAsSpending(id, categoryID: SpendingCategory.other)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 500_00), awaiting: .zero))
    }

    @Test("Merging a duplicate keeps one purchase with all its evidence")
    func duplicates() async throws {
        let store = try LedgerStore.inMemory(kind: .demo, now: Fixture.now)
        try await DemoLedger.seedIfEmpty(store, now: Fixture.now, calendar: Fixture.calendar)
        func openPair() async throws -> ReviewItem.DuplicatePair? {
            for case .possibleDuplicate(let pair) in try await store.reviewItems() { return pair }
            return nil
        }
        let pair = try #require(try await openPair())
        #expect(pair.kept.entry.lifecycle == .confirmed)
        let before = try await store.export().contents
        let total = try await store.spending()

        let merge = try await store.mergeDuplicate(pair.link.id)
        #expect(try await store.detail(for: merge.entryID).observations.count == 2)
        #expect(try await store.spending().confirmed == total.confirmed)
        #expect(try await store.spending().awaiting == total.awaiting.subtracting(.inr(paise: 480_00)))
        #expect(try await openPair() == nil)
        try await store.undo(merge.undo)
        #expect(try await store.export().contents == before)

        let keep = try await store.keepBoth(pair.link.id)
        #expect(try await openPair() == nil)
        #expect(try await store.spending() == total)
        try await store.undo(keep.undo)
        #expect(try await openPair() != nil)
    }

    @Test("Purchases saved without a name are never grouped or remembered, even after an edit")
    func unnamedPurchases() async throws {
        let store = try await LedgerStore.fixture()
        for paise in [Int64(50_00), 60_00] {
            let id = try await store.add(paise: paise, merchant: "", account: Account.defaultCashID)
            let entry = try await store.entry(id)
            _ = try await store.update(id, with: EntryDraft(
                amount: .inr(paise: paise + 1_00), merchantName: entry.merchantName,
                accountID: Account.defaultCashID, paymentMethod: .card, occurredAt: entry.occurredAt
            ))
            #expect(try await store.entry(id).merchantKey.isEmpty)
        }
        let items = try await store.reviewItems()
        #expect(items.count == 2)
        for case .unknownMerchant(let group) in items { #expect(!group.canBeRemembered) }
    }

    @Test("Forgetting a merchant can be undone and keeps past categories")
    func forgetting() async throws {
        let store = try await LedgerStore.fixture()
        let id = try await store.add(paise: 100_00, merchant: "Sharma Traders")
        _ = try await store.categorize(id, as: SpendingCategory.groceries, scope: .rememberForMerchant)
        let undo = try await store.forgetMerchant("sharma traders")
        #expect(try await store.merchantRules().isEmpty)
        #expect(try await store.entry(id).categoryID == SpendingCategory.groceries)
        try await store.undo(undo)
        #expect(try await store.merchantRules().count == 1)
    }

    @Test("Counting a payment as spending uses a remembered shop's category")
    func spendingUsesRules() async throws {
        let store = try await LedgerStore.fixture()
        let known = try await store.add(paise: 100_00, merchant: "Sharma Traders")
        _ = try await store.categorize(known, as: SpendingCategory.groceries, scope: .rememberForMerchant)
        let id = try await store.insertRaw(.unresolved, .confirmed, amount: .inr(paise: -500_00), merchant: "Sharma Traders")
        _ = try await store.markAsSpending(id, categoryID: nil)
        #expect(try await store.entry(id).categorySource == .rule)
        // A second tap must not replace the useful undo with an empty one.
        await #expect(throws: LedgerError.unsupportedEdit) { try await store.markAsSpending(id, categoryID: nil) }
    }

    @Test("One shop charging in two currencies does not break Review")
    func mixedCurrencies() async throws {
        let store = try await LedgerStore.fixture()
        try await store.insertRaw(.purchase, .confirmed, amount: .inr(paise: -100_00), merchant: "Duty Free")
        try await store.insertRaw(.purchase, .confirmed, amount: Money(minorUnits: -20_00, currencyCode: "USD"), merchant: "Duty Free")
        let items = try await store.reviewItems()
        #expect(Set(items.map(\.id)).count == 2)
    }
}
