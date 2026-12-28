import Foundation

/// A merchant name reduced to something stable enough to remember.
public struct MerchantIdentity: Hashable, Sendable {
    /// Exact key used by merchant rules. Empty when nothing identifies a merchant.
    public let key: String
    /// What a merchant Daijin knows sells, or any shop with such a name, as a
    /// pharmacy does. Applied automatically.
    public let knownCategoryID: SpendingCategory.ID?
    /// A guess from a word in the name. Only ever offered as a suggestion.
    public let suggestedCategoryID: SpendingCategory.ID?
    /// Payment gateways and wallets stand in for many different shops.
    public let isGateway: Bool

    public var canBeRemembered: Bool { !key.isEmpty && !isGateway }

    public init(name: String) {
        let tokens = Self.tokens(in: Self.withoutGatewayCode(name))

        if Self.gateways.contains(where: { tokens.starts(with: $0) }) {
            key = tokens.joined(separator: " ")
            knownCategoryID = nil
            suggestedCategoryID = nil
            isGateway = true
            return
        }

        isGateway = false
        if let shop = KnownShops.shop(for: tokens) {
            key = shop.key
            knownCategoryID = shop.categoryID
            suggestedCategoryID = shop.categoryID
        } else {
            key = tokens.joined(separator: " ")
            knownCategoryID = KnownShops.category(fromWordsIn: tokens)
            suggestedCategoryID = knownCategoryID ?? KnownShops.suggestion(for: tokens)
        }
    }

    // MARK: - Normalizing

    /// Banks print "RAZ*SWIGGY" for a shop paid through Razorpay.
    private static let gatewayCodes: Set<String> = ["raz", "pyu", "php", "cas", "pay"]

    private static func withoutGatewayCode(_ name: String) -> String {
        guard let star = name.firstIndex(of: "*"), gatewayCodes.contains(name[..<star].lowercased()) else { return name }
        let shop = name[name.index(after: star)...]
        return shop.contains(where: \.isLetter) ? String(shop) : name
    }

    /// Words that describe the payment rail or legal form, not the shop.
    private static let noise: Set<String> = [
        "pvt", "ltd", "limited", "private", "llp", "inc", "upi", "pos", "ecom", "txn", "payment", "payments", "www",
    ]

    /// "PRIVATE LIMITED" where a bank ran out of room.
    private static func isCutLegalForm(_ token: String) -> Bool {
        token.count >= 3 && ["private", "limited"].contains { $0.hasPrefix(token) }
    }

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

        // Axis has the least room, 11 characters, and may end on a space.
        if name.count >= 10, tokens.count > 1, isCutLegalForm(tokens[tokens.count - 1]) { tokens.removeLast() }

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

    private static let gateways: [[String]] = [
        "razorpay", "payu", "cashfree", "billdesk", "ccavenue", "juspay", "instamojo",
        "paytm", "phonepe", "google pay", "gpay", "amazon pay", "bharatpe", "mobikwik",
    ].map { $0.split(separator: " ").map(String.init) }
}
