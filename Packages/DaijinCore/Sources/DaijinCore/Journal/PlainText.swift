import Foundation

/// Text as it is compared, never as it is shown: small letters, no accents and
/// single spaces. "Café " and "cafe" are one.
enum PlainText {
    /// Only the accents of Latin letters go. In Tamil or Kannada a mark is part
    /// of the letter, and without it another word would stand there.
    static func folded(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text.lowercased() }
        let apart = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).decomposedStringWithCanonicalMapping
        let kept = String(String.UnicodeScalarView(apart.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) }))
        return kept.precomposedStringWithCanonicalMapping
    }

    /// The words of a text, folded, without anything between them.
    static func words(_ text: String) -> [String] {
        folded(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// One line with single spaces.
    static func line(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
