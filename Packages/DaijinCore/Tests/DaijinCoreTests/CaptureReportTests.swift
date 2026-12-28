import Foundation
import Testing
@testable import DaijinCore

@Suite("What a tap or a message tells the capture window (made-up payments only)")
struct CaptureReportTests {
    private let paid = Fixture.date(15, 13)

    @Test("A tap reports its own identifier, its time and the shop's key, and no amount")
    func tap() {
        let tap = WalletTap(id: "tap-1", amountText: "₹425.00", merchantText: "Kaapi Kiosk", cardLabel: nil, time: paid, receivedAt: paid + 2)
        let report = tap.captureReport
        #expect(report.sourceItemID == "tap-1")
        #expect(report.paidAt == paid)
        #expect(report.isTimeExact)
        #expect(report.merchantKey == MerchantIdentity(name: "Kaapi Kiosk").key)
        #expect(!report.isElsewhere)
        let window = report.window(coordinate: Spots.mylapore, accuracy: 0)
        #expect(window.sourceItemID == "tap-1" && window.openedAt == paid && window.merchantKey == report.merchantKey)
        // An accuracy of zero is no accuracy: the window falls back to its own.
        #expect(window.accuracy == nil && window.fix != nil)
    }

    @Test("Only a payment of the last half hour is fresh, and never one whose time isn't known", arguments: [
        (0.0, true), (1_740.0, true), (1_800.0, false), (86_400.0, false), (-60.0, true), (-3_600.0, false),
    ] as [(Double, Bool)])
    func fresh(age: Double, isFresh: Bool) {
        #expect(CaptureReport(sourceItemID: "a", paidAt: paid, merchantName: "Kaapi Kiosk").isFresh(at: paid + age) == isFresh)
        #expect(!CaptureReport(sourceItemID: "a", paidAt: paid, isTimeExact: false, merchantName: "Kaapi Kiosk").isFresh(at: paid + age))
    }

    @Test("A shop known for something other than a meal out, and a gateway, ask for no photo")
    func elsewhere() {
        #expect(CaptureReport(sourceItemID: "a", paidAt: paid, merchantName: "Apollo Pharmacy").isElsewhere)
        #expect(CaptureReport(sourceItemID: "b", paidAt: paid, merchantName: "Razorpay").isElsewhere)
        #expect(!CaptureReport(sourceItemID: "c", paidAt: paid, merchantName: "").isElsewhere)
        #expect(CaptureReport(sourceItemID: "c", paidAt: paid, merchantName: "").window().merchantKey == nil)
    }

    @Test("Only a bank message about money spent at a shop reports anything")
    func message() {
        let day = "15-12-2026"
        let spent = "Spent INR 425\nAxis Bank Card no. XX4321\n\(day) 13:05:22 IST\nKAAPI KIOSK\nAvl Limit: INR 88000"
        guard case .keep(let delivery) = BankDelivery.sms(spent, sender: nil, receivedAt: paid) else {
            Issue.record("The message wasn't kept")
            return
        }
        let report = delivery.captureReport
        #expect(report != nil)
        #expect(report?.merchantKey == MerchantIdentity(name: "KAAPI KIOSK").key)
        #expect(report?.sourceItemID.isEmpty == false)

        let refund = "INR 100.00 refund credited to your Axis Bank Credit Card XX4321 from KAAPI KIOSK on \(day) 13:09:00."
        if case .keep(let other) = BankDelivery.sms(refund, sender: nil, receivedAt: paid) { #expect(other.captureReport == nil) }
        if case .keep(let unread) = BankDelivery.sms("INR 700.00 was debited somehow. Axis Bank", sender: nil, receivedAt: paid) {
            #expect(unread.captureReport == nil)
        }
    }

    @Test("Where the tap was can be added to its window once, a moment later")
    func noteWhere() async throws {
        let store = try await JournalStore.fixture()
        let opening = try await store.openWindow(CaptureWindow(sourceItemID: "tap-1", openedAt: paid, merchantKey: "kaapi kiosk"), now: paid + 5)
        #expect(opening.shouldPrompt && opening.window.fix == nil)
        #expect(try await store.noteWhere(Spots.mylapore, accuracy: 20, forWindow: "tap-1"))
        #expect(try await store.window("tap-1")?.fix == PlaceMatcher.Fix(coordinate: Spots.mylapore, accuracy: 20))
        // What is known stays, and a fix that says nothing is not kept.
        #expect(try await !store.noteWhere(Spots.mylapore.moved(east: 400), accuracy: 5, forWindow: "tap-1"))
        #expect(try await !store.noteWhere(Coordinate(latitude: 200, longitude: 0), accuracy: 5, forWindow: "tap-2"))
        #expect(try await store.window("tap-1")?.coordinate == Spots.mylapore)

        #expect(try await !store.isShopRemembered("kaapi kiosk"))
        try await store.rememberShop("kaapi kiosk", at: Spots.kiosk.id, now: paid)
        #expect(try await store.isShopRemembered("kaapi kiosk"))
        #expect(try await !store.isShopRemembered(""))
    }
}
