import Foundation

/// How long a line is for the server. Postgres counts Unicode scalars and
/// Swift counts what looks like one letter: a family emoji is one of those and
/// seven of the others. Editors, the pretend server and the adapter all count
/// here, so nothing is typed that the server then won't take, and nothing is
/// cut on its way there.
public enum ServerText {
    public static func length(_ text: String) -> Int { text.unicodeScalars.count }

    public static func fits(_ text: String, _ limit: Int) -> Bool { length(text) <= limit }

    /// For an editor, while the user types, and for a name that isn't the
    /// user's words. Only whole letters go: never half an emoji.
    public static func shortened(_ text: String, to limit: Int) -> String {
        guard !fits(text, limit) else { return text }
        var kept = "", length = 0
        for letter in text {
            length += letter.unicodeScalars.count
            guard length <= limit else { break }
            kept.append(letter)
        }
        return kept
    }
}
