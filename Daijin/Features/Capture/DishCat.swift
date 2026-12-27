import Foundation

extension CatArt {
    /// The cat with what the user had, where there is a drawing of it: a ghee
    /// roast is a dosa, a filter coffee comes in chai's tumbler. The first dish
    /// that fits counts.
    init?(having note: String) {
        for dish in note.lowercased().split(whereSeparator: { ",&/\n".contains($0) }) {
            let words = Set(dish.split { !$0.isLetter }.map(String.init))
            let found = Self.dishes.first { _, names in
                names.contains { name in name.contains(" ") ? dish.contains(name) : words.contains(name) || words.contains(name + "s") }
            }
            guard let found else { continue }
            self = found.art
            return
        }
        return nil
    }

    private static let dishes: [(art: CatArt, names: [String])] = [
        (.dosa, ["dosa", "dosai", "ghee roast", "uttapam", "adai", "pesarattu"]),
        (.biryani, ["biryani", "biriyani", "pulao", "pulav", "fried rice", "mandi"]),
        (.paniPuri, ["pani puri", "panipuri", "golgappa", "puchka", "chaat", "bhel", "sev puri"]),
        (.thali, ["thali", "meals", "sadya", "sappadu", "mini tiffin"]),
        (.samosa, ["samosa", "kachori", "vada pav", "pakora", "pakoda", "bajji", "puff"]),
        (.iceCream, ["ice cream", "gelato", "kulfi", "sundae", "falooda", "softy"]),
        (.mango, ["mango", "aamras"]),
        (.cake, ["cake", "pastry", "brownie", "cheesecake", "tiramisu", "muffin", "cupcake", "croissant"]),
        (.juice, ["juice", "soda", "milkshake", "shake", "smoothie", "lassi", "lemonade", "beer", "cocktail", "mojito"]),
        (.chai, ["chai", "tea", "coffee", "kaapi", "cappuccino", "latte", "espresso", "flat white", "cortado", "americano"]),
    ]
}
