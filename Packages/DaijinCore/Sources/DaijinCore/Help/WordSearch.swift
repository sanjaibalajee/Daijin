import Foundation

/// Finds a setting or an answer by any of its words, however they are typed.
public enum WordSearch {
    /// Whether every word typed begins a word of one of the texts. Nothing
    /// typed finds everything.
    public static func finds(_ typed: String, in texts: [String]) -> Bool {
        let words = PlainText.words(typed)
        guard !words.isEmpty else { return true }
        let there = texts.flatMap(PlainText.words)
        return words.allSatisfy { word in there.contains { $0.hasPrefix(word) } }
    }

    /// Those that match, the ones found by `name` alone first, each in the order given.
    public static func matches<Element>(
        _ typed: String, in elements: [Element], name: (Element) -> String, words: (Element) -> [String]
    ) -> [Element] {
        let byName = elements.map { finds(typed, in: [name($0)]) }
        let named = zip(elements, byName).filter(\.1).map(\.0)
        return named + zip(elements, byName).filter { !$0.1 && finds(typed, in: [name($0.0)] + words($0.0)) }.map(\.0)
    }
}
