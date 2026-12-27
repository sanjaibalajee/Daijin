import Foundation

extension TownAtlas {
    /// Towns whose name, or a word of it, begins with what was typed. Those that
    /// begin with it come first, then those in `country`, then the wider ones.
    public func towns(matching typed: String, country: String? = nil, limit: Int = 20) -> [Town] {
        let asked = PlainText.folded(PlainText.line(typed))
        guard !asked.isEmpty else { return [] }
        let found = towns.compactMap { town -> (town: Town, begins: Bool)? in
            let name = PlainText.folded(town.name)
            if name.hasPrefix(asked) { return (town, true) }
            return name.contains(" \(asked)") ? (town, false) : nil
        }
        func rank(_ found: (town: Town, begins: Bool)) -> (Int, Int, Double) {
            (found.begins ? 0 : 1, found.town.country == country ? 0 : 1, -found.town.reach)
        }
        return found.sorted { one, other in
            let first = rank(one), second = rank(other)
            return first == second ? one.town < other.town : first < second
        }
        .prefix(limit).map(\.town)
    }
}
