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

        return today + thisWeek + lastWeek + earlier + olderMonths + eatingOut
    }()

    /// Cafés and restaurants the invented person went to, for the demo journal's
    /// visits to stand on. Every shop is made up. None falls in the demo's
    /// current week, whose totals the screens and their tests know by heart.
    static let eatingOut: [Payment] = {
        let card = axisCardID, other = hsbcCardID, bank = hsbcSavingsID
        func paid(
            _ id: String, _ day: Int, _ hour: Int, _ minute: Int, _ merchant: String, _ rupees: Int64, _ account: Account.ID,
            _ method: LedgerEntry.PaymentMethod
        ) -> Payment {
            let evidence: [Evidence] = account == bank ? [.sms] : method == .applePay ? [.tap, .sms, .statement] : [.sms, .statement]
            return .init(
                id: id, day: day, hour: hour, minute: minute, merchant: merchant, paise: -rupees * 100, account: account, method: method,
                lifecycle: account == bank ? .confirmed : .posted, category: SpendingCategory.cafes, evidence: evidence
            )
        }
        return [
            paid("kaapi-1", -135, 8, 20, "Kaapi Kadai", 60, bank, .upi),
            paid("kaapi-2", -96, 8, 45, "Kaapi Kadai", 110, bank, .upi),
            paid("kaapi-3", -61, 9, 5, "Kaapi Kadai", 60, bank, .upi),
            paid("kaapi-4", -33, 8, 30, "Kaapi Kadai", 150, bank, .upi),
            paid("kaapi-5", -9, 8, 40, "Kaapi Kadai", 60, bank, .upi),
            paid("kaapi-6", -2, 8, 15, "Kaapi Kadai", 95, bank, .upi),
            paid("bakehouse-1", -75, 17, 10, "Marina Bakehouse", 340, card, .applePay),
            paid("bakehouse-2", -20, 10, 30, "Marina Bakehouse", 280, card, .card),
            paid("thinnai-1", -110, 13, 15, "Thinnai Tiffin Room", 220, bank, .upi),
            paid("thinnai-2", -47, 20, 5, "Thinnai Tiffin Room", 180, bank, .upi),
            paid("thinnai-3", -5, 13, 10, "Thinnai Tiffin Room", 240, bank, .upi),
            paid("brew-1", -68, 21, 40, "Adyar Brew Works", 1_150, other, .card),
            paid("brew-2", -26, 21, 15, "Adyar Brew Works", 890, other, .card),
            paid("neithal-1", -40, 14, 20, "Neithal Seafood Kitchen", 780, card, .card),
            paid("poonga-1", -54, 16, 40, "Poonga Café", 420, card, .applePay),
            paid("sakkarai-1", -29, 21, 0, "Sakkarai Ice Cream", 260, bank, .upi),
            paid("pizzeria-1", -88, 20, 50, "Tower Park Pizzeria", 640, card, .card),
            paid("pizzeria-2", -17, 21, 5, "Tower Park Pizzeria", 720, card, .card),
            paid("biryani-1", -124, 14, 5, "Mount Road Biryani Mahal", 380, bank, .upi),
            paid("biryani-2", -8, 13, 50, "Mount Road Biryani Mahal", 320, bank, .upi),
            paid("burger-1", -100, 20, 15, "Indiranagar Burger Garage", 520, other, .applePay),
            // The weekend in Pondicherry.
            paid("pondy-1", -176, 21, 10, "Rue Suffren Crêperie", 860, card, .card),
            paid("pondy-2", -175, 10, 25, "Rue Suffren Crêperie", 420, card, .card),
            paid("burger-2", -38, 13, 35, "Indiranagar Burger Garage", 480, other, .card),
        ]
    }()

    /// Five more months of ordinary life, 30 days apart, so there is a past to
    /// step back to. Amounts vary by a fixed rule, and are the same every time.
    private static let olderMonths: [Payment] = {
        let card = axisCardID, other = hsbcCardID, bank = hsbcSavingsID, cash = Account.defaultCashID
        struct Habit {
            var day: Int
            var merchant: String
            var rupees: Int64
            var account: Account.ID
            var method: LedgerEntry.PaymentMethod
            var category: SpendingCategory.ID?
            /// Rent and subscriptions cost the same each month.
            var isFixed = false
        }
        let habits: [Habit] = [
            .init(day: -8, merchant: "Amazon", rupees: 1_349, account: other, method: .card),
            .init(day: -9, merchant: "DMart", rupees: 1_120, account: bank, method: .card),
            .init(day: -13, merchant: "Netflix", rupees: 649, account: card, method: .card, isFixed: true),
            .init(day: -14, merchant: "Third Wave Coffee", rupees: 380, account: other, method: .applePay),
            .init(day: -16, merchant: "BigBasket", rupees: 1_760, account: card, method: .card),
            .init(day: -17, merchant: "Swiggy", rupees: 455, account: card, method: .card),
            .init(day: -19, merchant: "Lakshmi Stores", rupees: 360, account: bank, method: .upi, category: SpendingCategory.groceries),
            .init(day: -21, merchant: "Uber", rupees: 286, account: other, method: .applePay),
        ]
        // From here on only in the months the sample had none of so far.
        let past: [Habit] = [
            .init(day: -1, merchant: "Apollo Pharmacy", rupees: 420, account: card, method: .applePay),
            .init(day: -2, merchant: "Airtel", rupees: 699, account: card, method: .card, isFixed: true),
            .init(day: -4, merchant: "Zomato", rupees: 612, account: card, method: .card),
            .init(day: -5, merchant: "PVR Inox", rupees: 780, account: other, method: .card),
            .init(day: -7, merchant: "BESCOM", rupees: 1_380, account: bank, method: .upi),
            .init(day: -10, merchant: "Vegetable market", rupees: 240, account: cash, method: .cash, category: SpendingCategory.groceries),
            .init(day: -11, merchant: "Myntra", rupees: 1_890, account: card, method: .card),
            .init(day: -20, merchant: "Rent", rupees: 22_000, account: bank, method: .upi, category: SpendingCategory.home, isFixed: true),
            .init(day: -23, merchant: "Swiggy", rupees: 540, account: card, method: .card),
        ]
        var payments: [Payment] = []
        for month in 0...5 {
            for (index, habit) in (month == 0 ? habits : habits + past).enumerated() {
                let change = habit.isFixed ? 0 : Int64((month * 37 + index * 53) % 45 - 20)
                payments.append(.init(
                    id: "m\(month)-\(index)", day: habit.day - month * 30, hour: 9 + index % 11, minute: (index * 17 + month * 7) % 60,
                    merchant: habit.merchant, paise: -(habit.rupees * (100 + change)), account: habit.account, method: habit.method,
                    lifecycle: habit.account == cash ? .confirmed : .posted, category: habit.category,
                    evidence: habit.account == cash ? [.manual] : [.sms, .statement]
                ))
            }
            payments.append(.init(
                id: "salary-\(month)", day: 0, monthsBack: month, hour: 10, minute: 0, merchant: "Salary", paise: 85_000_00,
                account: bank, method: .bankTransfer, kind: .income, evidence: [.sms]
            ))
            for (account, name, rupees) in [(card, "Axis Credit Card payment", Int64(9_400 + month * 310)), (other, "HSBC Credit Card payment", Int64(3_150 - month * 120))] {
                // The latest Axis bill is paid in the current week.
                guard month > 0 || account == other else { continue }
                for (side, paise, at) in [("bank", -rupees * 100, bank), ("card", rupees * 100, account)] {
                    payments.append(.init(
                        id: "bill-\(account == card ? "axis" : "hsbc")-\(month)-\(side)", day: -10 - month * 30, hour: 21, minute: 0, merchant: name,
                        paise: paise, account: at, method: .bankTransfer, kind: .cardRepayment, evidence: [.sms]
                    ))
                }
            }
        }
        return payments
    }()

    /// One paid this week, one still to pay, and a few that were paid before. Days
    /// count from the start of the demo's current week.
    static let bills: [(card: Account.ID, issued: Int, due: Int, total: Int64, minimum: Int64)] = [
        (axisCardID, -14, 6, 12_500_00, 625_00),
        (axisCardID, -54, -34, 9_710_00, 486_00),
        (axisCardID, -84, -64, 10_020_00, 501_00),
        (hsbcCardID, -6, 13, 6_420_00, 321_00),
        (hsbcCardID, -27, -7, 3_150_00, 158_00),
        (hsbcCardID, -57, -37, 3_030_00, 152_00),
    ]

    /// Joins the two sides of each older bill.
    static let olderBillLinks: [(kind: EntryLink.Kind, from: String, to: String)] = olderMonths
        .filter { $0.kind == .cardRepayment && $0.paise < 0 }
        .map { (.transferCounterpart, $0.id, $0.id.replacing("-bank", with: "-card")) }
}
