import Foundation

/// Something the user had, as they wrote it. A note names one or several, and
/// the same dish written in two ways counts as one.
public struct Dish: Identifiable, Hashable, Sendable {
    /// What makes two spellings one dish: "2 Filter coffees" is "filter coffee".
    public var id: String
    /// As it was written last.
    public var name: String
    public var visitCount: Int

    /// What a note names, split where people put a comma or an "and".
    static func parts(of note: String) -> [String] {
        note.replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive)
            .split { ",;&+/\n".contains($0) }
            .map { withoutCount(PlainText.line(String($0))) }
            .filter { !$0.isEmpty }
    }

    static func key(_ text: String) -> String { PlainText.words(text).map(stem).joined(separator: " ") }

    /// "2 idlis" and "2x idli" are about idlis. More than six of one thing is
    /// rather a name, as in "7 Up".
    private static func withoutCount(_ text: String) -> String {
        guard let match = text.prefixMatch(of: #/[1-6]\s*[xX×]?\s+/#) else { return text }
        return String(text[match.range.upperBound...])
    }

    /// One form for a word and its plural. Only for comparing: "curry" and
    /// "curries" both come out as "curri", which nobody ever sees.
    static func stem(_ word: String) -> String {
        var word = word
        if word.count > 3 {
            if word.hasSuffix("ies") {
                word = word.dropLast(3) + "i"
            } else if ["ches", "shes", "xes", "sses", "oes"].contains(where: word.hasSuffix) {
                word.removeLast(2)
            } else if word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") {
                word.removeLast()
            }
            // A quiche is as good as its plural.
            if word.hasSuffix("che") { word.removeLast() }
        }
        if word.count > 2 {
            if word.hasSuffix("ie") { word.removeLast() } else if word.hasSuffix("y") { word = word.dropLast() + "i" }
        }
        return spellings[word] ?? word
    }

    /// Dishes everybody here writes in more than one way, by their stem.
    private static let spellings: [String: String] = [
        "dosai": "dosa", "vadai": "vada", "wada": "vada",
        "biriyani": "biryani", "briyani": "biryani", "biriani": "biryani",
        "porotta": "parotta", "barotta": "parotta", "parota": "parotta",
        "capuccino": "cappuccino", "cappucino": "cappuccino", "capucino": "cappuccino",
        "expresso": "espresso", "omlet": "omelette", "omlette": "omelette", "omelet": "omelette",
    ]
}
