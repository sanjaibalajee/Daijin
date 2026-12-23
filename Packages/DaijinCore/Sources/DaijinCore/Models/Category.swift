import Foundation

public struct SpendingCategory: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<SpendingCategory>

    public let id: ID
    public var name: String
    /// SF Symbol name. Stored as text so the core stays free of UI frameworks.
    public var symbol: String
    /// Counts toward the optional weekly flexible-spending limit.
    public var isFlexible: Bool
    public var sortOrder: Int

    public init(id: ID, name: String, symbol: String, isFlexible: Bool, sortOrder: Int) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.isFlexible = isFlexible
        self.sortOrder = sortOrder
    }
}

extension SpendingCategory {
    public static let foodDelivery = ID("food-delivery")
    public static let cafes = ID("cafes")
    public static let groceries = ID("groceries")
    public static let transport = ID("transport")
    public static let shopping = ID("shopping")
    public static let entertainment = ID("entertainment")
    public static let bills = ID("bills")
    public static let home = ID("home")
    public static let health = ID("health")
    public static let travel = ID("travel")
    public static let fees = ID("fees")
    public static let other = ID("other")

    /// Every ledger starts with these, so no category setup is ever required.
    public static let builtIn: [SpendingCategory] = [
        .init(id: foodDelivery, name: "Food delivery", symbol: "takeoutbag.and.cup.and.straw.fill", isFlexible: true, sortOrder: 0),
        .init(id: cafes, name: "Cafés & eating out", symbol: "cup.and.saucer.fill", isFlexible: true, sortOrder: 1),
        .init(id: groceries, name: "Groceries", symbol: "basket.fill", isFlexible: false, sortOrder: 2),
        .init(id: transport, name: "Getting around", symbol: "car.fill", isFlexible: true, sortOrder: 3),
        .init(id: shopping, name: "Shopping", symbol: "bag.fill", isFlexible: true, sortOrder: 4),
        .init(id: entertainment, name: "Fun", symbol: "popcorn.fill", isFlexible: true, sortOrder: 5),
        .init(id: bills, name: "Bills & recharges", symbol: "bolt.fill", isFlexible: false, sortOrder: 6),
        .init(id: home, name: "Home & rent", symbol: "house.fill", isFlexible: false, sortOrder: 7),
        .init(id: health, name: "Health", symbol: "cross.case.fill", isFlexible: false, sortOrder: 8),
        .init(id: travel, name: "Travel", symbol: "airplane", isFlexible: true, sortOrder: 9),
        .init(id: fees, name: "Fees & charges", symbol: "percent", isFlexible: false, sortOrder: 10),
        .init(id: other, name: "Other", symbol: "square.grid.2x2.fill", isFlexible: true, sortOrder: 11),
    ]
}
