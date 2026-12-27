import Foundation

/// Takes the readable text out of an email's HTML in one pass that never goes
/// back. Anyone can send the user a mail made to be slow to read, so the work has
/// to stay in proportion to its length whatever is in it.
struct MarkupReader {
    private let bytes: [UInt8]
    private var position = 0
    private var text: [UInt8] = []
    /// Elements whose closing tag doesn't come any more.
    private var unclosed: Set<String> = []
    /// How many bytes were looked at, some of them more than once.
    private(set) var steps = 0

    init(_ html: String) { bytes = Array(html.utf8) }

    /// Tags are gone, with a new line where the page has one. What a reader of
    /// the mail wouldn't see is gone with its text.
    mutating func read() -> String {
        text.reserveCapacity(bytes.count)
        while position < bytes.count {
            steps += 1
            if bytes[position] != UInt8(ascii: "<") {
                text.append(bytes[position])
                position += 1
            } else if starts(with: "<!--", at: position) {
                position = commentEnd(from: position + 4) ?? bytes.count
                text.append(UInt8(ascii: " "))
            } else if let end = tagEnd(from: position + 1) {
                readTag(to: end)
            } else {
                // No tag is finished after this, so the rest is text.
                text.append(contentsOf: bytes[position...])
                position = bytes.count
            }
        }
        return String(decoding: text, as: UTF8.self)
    }

    // MARK: - Tags

    private static let neverSeen: Set<String> = ["head", "style", "script", "title", "noscript"]
    /// Without a closing tag these take the rest of the page.
    private static let swallowing: Set<String> = ["style", "script", "title"]
    private static let hideable: Set<String> = ["div", "span", "p", "td"]
    private static let isHidden = Pattern("display\\s*:\\s*none")
    private static let blocks: Set<String> = ["p", "div", "tr", "table", "li", "ul", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote"]

    /// `end` is the tag's ">".
    private mutating func readTag(to end: Int) {
        var start = position + 1
        let isClosing = bytes[start] == UInt8(ascii: "/")
        if isClosing { start += 1 }
        let name = String(decoding: bytes[start..<end].prefix(while: Self.isWord), as: UTF8.self).lowercased()
        let tag = start..<end
        position = end + 1

        if !isClosing, Self.neverSeen.contains(name) || Self.hideable.contains(name) && Self.isHidden.isFound(in: String(decoding: bytes[tag], as: UTF8.self)) {
            let next = elementEnd(of: name, from: position)
            if next != nil || Self.swallowing.contains(name) {
                position = next ?? bytes.count
                text.append(UInt8(ascii: " "))
                return
            }
        }
        if Self.blocks.contains(name) || name == "br" && !isClosing {
            text.append(UInt8(ascii: "\n"))
        } else if isClosing, name == "td" || name == "th" {
            text.append(UInt8(ascii: " "))
        }
    }

    // MARK: - Looking ahead

    private mutating func tagEnd(from start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            steps += 1
            if bytes[index] == UInt8(ascii: ">") { return index }
            index += 1
        }
        return nil
    }

    private mutating func commentEnd(from start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            steps += 1
            if bytes[index] == UInt8(ascii: "-"), starts(with: "-->", at: index) { return index + 3 }
            index += 1
        }
        return nil
    }

    /// Past the next closing tag of this name. Once there is none, it isn't
    /// looked for again.
    private mutating func elementEnd(of name: String, from start: Int) -> Int? {
        guard !unclosed.contains(name) else { return nil }
        var index = start
        while index < bytes.count {
            steps += 1
            if bytes[index] == UInt8(ascii: "<"), starts(with: "</" + name, at: index) {
                var end = index + 2 + name.utf8.count
                while end < bytes.count, Self.isSpace(bytes[end]) {
                    end += 1
                    steps += 1
                }
                if end < bytes.count, bytes[end] == UInt8(ascii: ">") { return end + 1 }
            }
            index += 1
        }
        unclosed.insert(name)
        return nil
    }

    /// `word` in lower case, found in either.
    private func starts(with word: String, at start: Int) -> Bool {
        guard start + word.utf8.count <= bytes.count else { return false }
        return zip(word.utf8, bytes[start...]).allSatisfy { expected, byte in
            let isCapital = (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            return expected == (isCapital ? byte + 32 : byte)
        }
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }

    private static func isWord(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
        default: false
        }
    }
}
