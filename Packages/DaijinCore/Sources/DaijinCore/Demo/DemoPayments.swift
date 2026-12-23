import Foundation

extension DemoLedger {
    /// Day 0 is the first day of the demo's current week and day 4 is "today".
    static let payments: [Payment] = {
        let card = axisCardID
        let bank = hsbcSavingsID
        let cash = Account.defaultCashID

        let today: [Payment] = [
            .init(id: "swiggy-5", day: 4, hour: 20, minute: 4, merchant: "Swiggy", paise: -618_00, account: card, method: .card, evidence: [.sms]),
            .init(id: "uber-2", day: 4, hour: 18, minute: 42, merchant: "Uber", paise: -312_00, account: card, method: .applePay, lifecycle: .provisional, evidence: [.tap]),
            .init(id: "chai", day: 4, hour: 16, minute: 15, merchant: "Tea stall", paise: -40_00, account: cash, method: .cash, category: SpendingCategory.cafes, evidence: [.manual]),
            .init(id: "tokai-alert", day: 4, hour: 13, minute: 6, merchant: "Blue Tokai Coffee", paise: -480_00, account: card, method: .card, evidence: [.sms]),
            .init(id: "tokai-tap", day: 4, hour: 13, minute: 5, merchant: "Blue Tokai", paise: -480_00, account: card, method: .applePay, lifecycle: .provisional, evidence: [.tap]),
            .init(id: "lakshmi-3", day: 4, hour: 9, minute: 20, merchant: "Lakshmi Stores", paise: -215_00, account: bank, method: .upi, evidence: [.sms]),
        ]

        let thisWeek: [Payment] = [
            .init(id: "ananya", day: 3, hour: 21, minute: 10, merchant: "Ananya Rao", paise: -5_000_00, account: bank, method: .upi, kind: .unresolved, evidence: [.sms]),
            .init(id: "swiggy-4", day: 3, hour: 20, minute: 31, merchant: "Swiggy", paise: -462_00, account: card, method: .card, evidence: [.sms, .email]),
            .init(id: "park-cafe", day: 3, hour: 17, minute: 48, merchant: "Cubbon Park Café", paise: -180_00, account: card, method: .applePay, category: SpendingCategory.cafes, evidence: [.tap, .sms]),
            .init(id: "lakshmi-2", day: 3, hour: 8, minute: 55, merchant: "Lakshmi Stores", paise: -340_00, account: bank, method: .upi, evidence: [.sms]),
            .init(id: "swiggy-3", day: 2, hour: 21, minute: 2, merchant: "Swiggy", paise: -547_00, account: card, method: .card, evidence: [.sms, .email]),
            .init(id: "bms-failed", day: 2, hour: 19, minute: 12, merchant: "BookMyShow", paise: -1_850_00, account: bank, method: .upi, lifecycle: .failed, evidence: [.sms]),
            .init(id: "airtel", day: 2, hour: 11, minute: 30, merchant: "Airtel", paise: -699_00, account: card, method: .card, evidence: [.sms, .email]),
            .init(id: "myntra-refund", day: 2, hour: 10, minute: 5, merchant: "Myntra", paise: 899_00, account: card, method: .card, kind: .refund, evidence: [.email]),
            .init(id: "bill-bank", day: 1, hour: 22, minute: 0, merchant: "Axis Credit Card payment", paise: -12_500_00, account: bank, method: .bankTransfer, kind: .cardRepayment, evidence: [.sms]),
            .init(id: "bill-card", day: 1, hour: 22, minute: 0, merchant: "Axis Credit Card payment", paise: 12_500_00, account: card, method: .bankTransfer, kind: .cardRepayment, evidence: [.email]),
            .init(id: "zepto", day: 1, hour: 19, minute: 25, merchant: "Zepto", paise: -612_00, account: bank, method: .upi, evidence: [.sms]),
            .init(id: "uber-1", day: 1, hour: 9, minute: 8, merchant: "Uber", paise: -246_18, account: card, method: .card, evidence: [.sms, .email]),
            .init(id: "swiggy-2", day: 0, hour: 20, minute: 47, merchant: "Swiggy", paise: -389_50, account: card, method: .card, evidence: [.sms, .email]),
            .init(id: "third-wave", day: 0, hour: 11, minute: 20, merchant: "Third Wave Coffee", paise: -425_00, account: card, method: .applePay, lifecycle: .posted, evidence: [.tap, .sms, .email, .statement]),
            .init(id: "metro", day: 0, hour: 9, minute: 2, merchant: "Namma Metro", paise: -200_00, account: bank, method: .upi, evidence: [.sms]),
            .init(id: "netflix-next", day: 6, hour: 9, minute: 0, merchant: "Netflix", paise: -649_00, account: card, method: .card, lifecycle: .scheduled, evidence: [.email]),
        ]

        // The refund and the big grocery shop sit late in the week, so the two
        // weeks compare fairly up to the same evening.
        let lastWeek: [Payment] = [
            .init(id: "bigbasket", day: -1, hour: 11, minute: 15, merchant: "BigBasket", paise: -1_845_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "pvr", day: -2, hour: 18, minute: 30, merchant: "PVR Inox", paise: -720_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "myntra", day: -2, hour: 14, minute: 10, merchant: "Myntra", paise: -2_598_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .email, .statement]),
            .init(id: "third-wave-0", day: -3, hour: 11, minute: 40, merchant: "Third Wave Coffee", paise: -350_00, account: card, method: .applePay, lifecycle: .posted, evidence: [.tap, .sms, .statement]),
            .init(id: "swiggy-1", day: -4, hour: 20, minute: 20, merchant: "Swiggy", paise: -410_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "balaji", day: -4, hour: 17, minute: 5, merchant: "Sri Balaji Entpr", paise: -1_250_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "lakshmi-1", day: -5, hour: 9, minute: 12, merchant: "Lakshmi Stores", paise: -410_00, account: bank, method: .upi, evidence: [.sms]),
            .init(id: "uber-0", day: -5, hour: 8, minute: 50, merchant: "Uber", paise: -198_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "vegetables", day: -6, hour: 18, minute: 0, merchant: "Vegetable market", paise: -160_00, account: cash, method: .cash, category: SpendingCategory.groceries, evidence: [.manual]),
            .init(id: "swiggy-0", day: -7, hour: 21, minute: 14, merchant: "Swiggy", paise: -329_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "metro-0", day: -7, hour: 9, minute: 0, merchant: "Namma Metro", paise: -200_00, account: bank, method: .upi, evidence: [.sms]),
        ]

        let earlier: [Payment] = [
            .init(id: "atm-bank", day: -9, hour: 12, minute: 0, merchant: "ATM withdrawal", paise: -2_000_00, account: bank, method: .bankTransfer, kind: .ownTransfer, evidence: [.sms]),
            .init(id: "atm-cash", day: -9, hour: 12, minute: 0, merchant: "ATM withdrawal", paise: 2_000_00, account: cash, method: .bankTransfer, kind: .ownTransfer, evidence: [.sms]),
            .init(id: "apollo", day: -10, hour: 19, minute: 40, merchant: "Apollo Pharmacy", paise: -486_50, account: card, method: .applePay, lifecycle: .posted, evidence: [.tap, .sms, .statement]),
            .init(id: "bescom", day: -11, hour: 10, minute: 0, merchant: "BESCOM", paise: -1_420_00, account: bank, method: .upi, evidence: [.sms]),
            .init(id: "zomato", day: -12, hour: 20, minute: 55, merchant: "Zomato", paise: -534_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .statement]),
            .init(id: "decathlon", day: -15, hour: 16, minute: 25, merchant: "Decathlon", paise: -1_799_00, account: card, method: .applePay, lifecycle: .posted, evidence: [.tap, .sms, .statement]),
            .init(id: "irctc", day: -18, hour: 8, minute: 5, merchant: "IRCTC", paise: -1_265_00, account: card, method: .card, lifecycle: .posted, evidence: [.sms, .email, .statement]),
            .init(id: "rent", day: -20, hour: 9, minute: 30, merchant: "Rent", paise: -22_000_00, account: bank, method: .upi, category: SpendingCategory.home, evidence: [.sms]),
            .init(id: "card-fee", day: -22, hour: 6, minute: 0, merchant: "Card late fee", paise: -236_00, account: card, method: .card, kind: .fee, lifecycle: .posted, category: SpendingCategory.fees, evidence: [.statement]),
        ]

        return today + thisWeek + lastWeek + earlier
    }()
}
