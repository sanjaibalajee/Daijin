import Foundation

/// A merchant name reduced to something stable enough to remember.
public struct MerchantIdentity: Hashable, Sendable {
    /// Exact key used by merchant rules. Empty when nothing identifies a merchant.
    public let key: String
    /// Category of a merchant Daijin already knows. Applied automatically.
    public let knownCategoryID: SpendingCategory.ID?
    /// A guess from a word in the name. Only ever offered as a suggestion.
    public let suggestedCategoryID: SpendingCategory.ID?
    /// Payment gateways and wallets stand in for many different shops.
    public let isGateway: Bool

    public var canBeRemembered: Bool { !key.isEmpty && !isGateway }

    public init(name: String) {
        let tokens = Self.tokens(in: name)

        if Self.gateways.contains(where: { tokens.starts(with: $0) }) {
            key = tokens.joined(separator: " ")
            knownCategoryID = nil
            suggestedCategoryID = nil
            isGateway = true
            return
        }

        isGateway = false
        if let alias = Self.aliases.first(where: { tokens.starts(with: $0.tokens) }) {
            key = alias.tokens.joined(separator: " ")
            knownCategoryID = alias.categoryID
            suggestedCategoryID = alias.categoryID
        } else {
            key = tokens.joined(separator: " ")
            knownCategoryID = nil
            suggestedCategoryID = tokens.lazy.compactMap { Self.hints[$0] }.first
        }
    }

    // MARK: - Normalizing

    /// Words that describe the payment rail or legal form, not the shop.
    private static let noise: Set<String> = [
        "pvt", "ltd", "limited", "private", "llp", "inc", "upi", "pos", "ecom", "txn", "payment", "payments",
    ]

    private static func tokens(in name: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in name.lowercased() {
            if character.isLetter || character.isNumber {
                current += folded(character)
            } else if character == "'" || character == "’" {
                continue // "Domino's" and "Dominos" are the same shop.
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }

        let meaningful = tokens.filter { token in
            // Order numbers and terminal IDs change on every payment.
            let isReference = token.count >= 4 && token.allSatisfy(\.isNumber)
            return !isReference && !noise.contains(token)
        }
        // A name made only of noise words still has to stay distinguishable.
        return meaningful.isEmpty ? tokens.filter { !$0.allSatisfy(\.isNumber) } : meaningful
    }

    /// Removes Latin accents ("Café" and "Cafe") while leaving the vowel signs
    /// of Indian scripts intact.
    private static func folded(_ character: Character) -> String {
        guard let scalar = character.unicodeScalars.first, scalar.value < 0x0250 else {
            return String(character)
        }
        return String(character).folding(options: .diacriticInsensitive, locale: nil)
    }

    // MARK: - Known names

    private struct Alias: Sendable {
        let tokens: [String]
        let categoryID: SpendingCategory.ID
    }

    private static let gateways: [[String]] = [
        "razorpay", "payu", "cashfree", "billdesk", "ccavenue", "juspay", "instamojo",
        "paytm", "phonepe", "google pay", "gpay", "amazon pay", "bharatpe", "mobikwik",
    ].map { $0.split(separator: " ").map(String.init) }

    /// Longer names come first so "Swiggy Instamart" is not read as "Swiggy".
    private static let aliases: [Alias] = {
        let known: [(String, SpendingCategory.ID)] = [
            ("swiggy instamart", SpendingCategory.groceries),
            ("swiggy", SpendingCategory.foodDelivery),
            ("zomato", SpendingCategory.foodDelivery),
            ("eatclub", SpendingCategory.foodDelivery),
            ("third wave coffee", SpendingCategory.cafes),
            ("blue tokai", SpendingCategory.cafes),
            ("starbucks", SpendingCategory.cafes),
            ("chai point", SpendingCategory.cafes),
            ("zepto", SpendingCategory.groceries),
            ("blinkit", SpendingCategory.groceries),
            ("bigbasket", SpendingCategory.groceries),
            ("dmart", SpendingCategory.groceries),
            ("uber", SpendingCategory.transport),
            ("ola cabs", SpendingCategory.transport),
            ("rapido", SpendingCategory.transport),
            ("namma metro", SpendingCategory.transport),
            ("delhi metro", SpendingCategory.transport),
            ("myntra", SpendingCategory.shopping),
            ("flipkart", SpendingCategory.shopping),
            ("ajio", SpendingCategory.shopping),
            ("decathlon", SpendingCategory.shopping),
            ("bookmyshow", SpendingCategory.entertainment),
            ("pvr inox", SpendingCategory.entertainment),
            ("netflix", SpendingCategory.entertainment),
            ("spotify", SpendingCategory.entertainment),
            ("airtel", SpendingCategory.bills),
            ("jio", SpendingCategory.bills),
            ("bescom", SpendingCategory.bills),
            ("act fibernet", SpendingCategory.bills),
            ("apollo pharmacy", SpendingCategory.health),
            ("pharmeasy", SpendingCategory.health),
            ("irctc", SpendingCategory.travel),
            ("indigo airlines", SpendingCategory.travel),
            ("makemytrip", SpendingCategory.travel),
        ]
        return known
            .map { Alias(tokens: $0.0.split(separator: " ").map(String.init), categoryID: $0.1) }
            .sorted { $0.tokens.count > $1.tokens.count }
    }()

    private static let hints: [String: SpendingCategory.ID] = [
        "cafe": SpendingCategory.cafes,
        "coffee": SpendingCategory.cafes,
        "chai": SpendingCategory.cafes,
        "bakery": SpendingCategory.cafes,
        "restaurant": SpendingCategory.cafes,
        "darshini": SpendingCategory.cafes,
        "biryani": SpendingCategory.cafes,
        "kirana": SpendingCategory.groceries,
        "stores": SpendingCategory.groceries,
        "supermarket": SpendingCategory.groceries,
        "vegetables": SpendingCategory.groceries,
        "dairy": SpendingCategory.groceries,
        "auto": SpendingCategory.transport,
        "petrol": SpendingCategory.transport,
        "fuels": SpendingCategory.transport,
        "parking": SpendingCategory.transport,
        "pharmacy": SpendingCategory.health,
        "medicals": SpendingCategory.health,
        "clinic": SpendingCategory.health,
        "hospital": SpendingCategory.health,
        "electricity": SpendingCategory.bills,
        "broadband": SpendingCategory.bills,
        "rent": SpendingCategory.home,
        "hotel": SpendingCategory.travel,
        "textiles": SpendingCategory.shopping,
    ]
}
