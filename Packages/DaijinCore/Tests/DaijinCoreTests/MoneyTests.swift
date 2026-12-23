import Testing
@testable import DaijinCore

@Suite("Money parsing and minor-unit math")
struct MoneyTests {
    @Test("Parses Indian lakh-grouped rupee amounts to exact paise")
    func parsesIndianGroupedAmount() {
        let parsed = Money.parseINR("₹1,23,456.78")
        #expect(parsed == Money.inr(paise: 12_345_678))
    }

    @Test("Parses common Indian bank alert prefixes", arguments: [
        ("INR 425.50", Int64(42_550)),
        ("Rs. 1,425", Int64(142_500)),
        ("Rs 75.5", Int64(7_550)),
        ("-₹200.00", Int64(-20_000)),
        ("₹-200", Int64(-20_000)),
    ])
    func parsesBankAlertVariants(input: String, expectedPaise: Int64) {
        #expect(Money.parseINR(input) == Money.inr(paise: expectedPaise))
    }

    @Test("Rejects malformed or ambiguous currency inputs", arguments: [
        "",
        "INR",
        "12.345",
        "₹100.00.00",
        "USD 10.00",
        "₹1,2,3",
        "₹12,34",
        "₹,500",
        "₹1,,000",
        "₹१२३",
        "₹99999999999999999999",
    ])
    func rejectsInvalidInputs(input: String) {
        #expect(Money.parseINR(input) == nil)
    }

    @Test("Accepts Indian and international grouping", arguments: [
        ("₹1,23,456.78", Int64(12_345_678)),
        ("₹123,456.78", Int64(12_345_678)),
        ("₹12,34,56,789", Int64(1_234_567_89_00)),
        ("₹425", Int64(42_500)),
    ])
    func parsesGrouping(input: String, expectedPaise: Int64) {
        #expect(Money.parseINR(input) == .inr(paise: expectedPaise))
    }

    @Test("Formats with lakh and crore grouping", arguments: [
        (Int64(0), "₹0"),
        (Int64(5), "₹0.05"),
        (Int64(99_900), "₹999"),
        (Int64(100_000), "₹1,000"),
        (Int64(12_345_678), "₹1,23,456.78"),
        (Int64(1_234_567_89_10), "₹12,34,56,789.10"),
        (Int64(-20_050), "−₹200.50"),
    ])
    func formats(paise: Int64, expected: String) {
        #expect(Money.inr(paise: paise).formatted() == expected)
    }

    @Test("Formatted amounts parse back to the same paise", arguments: [Int64(1), 99, 100, 42_550, 12_345_678, 987_654_321_01])
    func roundTrips(paise: Int64) {
        let money = Money.inr(paise: paise)
        #expect(Money.parseINR(money.formatted()) == money)
        #expect(Money.parseINR(money.plainDecimal) == money)
    }

    @Test("Adds the amounts binary floating point gets wrong")
    func addsExactly() throws {
        let sum = try Money.sum(Array(repeating: Money.inr(paise: 10), count: 3))
        #expect(sum == .inr(paise: 30))
        #expect(try Money.inr(paise: 100).subtracting(.inr(paise: 1)) == .inr(paise: 99))
    }

    @Test("Overflow and mixed currencies throw instead of producing a wrong total")
    func refusesUnsafeMath() {
        #expect(throws: MoneyError.overflow) { try Money.inr(paise: .max).adding(.inr(paise: 1)) }
        #expect(throws: MoneyError.overflow) { try Money.inr(paise: .min).subtracting(.inr(paise: 1)) }
        #expect(throws: MoneyError.currencyMismatch) {
            try Money.inr(paise: 1).adding(Money(minorUnits: 1, currencyCode: "USD"))
        }
        #expect(Money.inr(paise: .min).magnitude == .inr(paise: .max))
        #expect(Money.inr(paise: .min).formatted().hasPrefix("−₹"))
    }

    @Test("Reads typed amounts exactly", arguments: [
        ("1234.50", ".", Int64(1_234_50)), ("425.", ".", 425_00), (".5", ".", 50), ("007", ".", 7_00),
        ("1,23,456.7", ".", 1_23_456_70), ("₹1,200", ".", 1_200_00), ("425,50", ",", 425_50), ("425,", ",", 425_00),
        ("१,२३४.५०", ".", 1_234_50), ("٤٢٥٫٥", "٫", 425_50),
    ])
    func readsTyping(typed: String, separator: String, paise: Int64) {
        #expect(AmountInput.money(from: typed, decimalSeparator: separator) == .inr(paise: paise))
    }

    @Test("Refuses unclear amounts instead of guessing", arguments: [
        ("", "."), ("0.00", "."), ("425.505", "."), ("1.2.3", "."), ("425,50", "."), ("1,234", ","), ("-5", "."), (".", "."), ("5²", "."), ("1.5.", "."), (".5.", "."), ("½", "."),
    ])
    func refusesUnclear(typed: String, separator: String) {
        #expect(AmountInput.money(from: typed, decimalSeparator: separator) == nil)
    }

    @Test("Prefilled amounts read back unchanged", arguments: [Int64(1), 50, 425_00, 1_234_50, 1_23_456_78], [".", ","])
    func prefills(paise: Int64, separator: String) {
        let money = Money.inr(paise: paise)
        let text = AmountInput.text(for: money, decimalSeparator: separator)
        #expect(AmountInput.money(from: text, decimalSeparator: separator) == money)
    }
}
