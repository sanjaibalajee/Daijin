import Foundation

/// A case-insensitive pattern with named groups. `NSRegularExpression` is
/// immutable and safe to share between threads, which `Regex` is not.
struct Pattern: Sendable {
    private let expression: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
        do {
            expression = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Invalid built-in pattern")
        }
    }

    struct Match {
        fileprivate let result: NSTextCheckingResult
        fileprivate let text: String

        /// A named group's text, or `nil` when it took no part in the match.
        subscript(name: String) -> String? {
            let range = result.range(withName: name)
            guard range.location != NSNotFound, let range = Range(range, in: text) else { return nil }
            return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var range: Range<String.Index>? { Range(result.range, in: text) }
    }

    func matches(in text: String) -> [Match] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { Match(result: $0, text: text) }
    }

    func first(in text: String) -> Match? {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).map { Match(result: $0, text: text) }
    }

    func isFound(in text: String) -> Bool { first(in: text) != nil }

    func replacing(in text: String, with replacement: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }
}

/// Turns message bodies into plain lines. Never loads anything: links, images
/// and styles are dropped as text, not rendered.
enum MailText {
    /// Longer bodies are newsletters. Alerts are a few kilobytes.
    static let largestBody = 400_000

    static func plain(fromHTML html: String) -> String {
        var text = String(html.prefix(largestBody))
        text = comments.replacing(in: text, with: " ")
        text = invisibleElements.replacing(in: text, with: " ")
        text = hiddenElements.replacing(in: text, with: " ")
        text = cellBreaks.replacing(in: text, with: " ")
        text = lineBreaks.replacing(in: text, with: "\n")
        text = tags.replacing(in: text, with: "")
        return tidy(decodingEntities(in: text))
    }

    /// Normalizes spaces and drops characters nobody can see, line by line.
    static func tidy(_ text: String) -> String {
        let visible = String(String.UnicodeScalarView(text.prefix(largestBody).unicodeScalars.compactMap { scalar in
            switch scalar.value {
            case 0x200B...0x200F, 0x2060, 0xFEFF, 0x00AD, 0x034F, 0x202A...0x202E: nil
            case 0x00A0, 0x2007, 0x202F, 0x0009: " "
            case 0x000D: "\n"
            default: scalar
            }
        }))
        return visible
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { spaces.replacing(in: String($0), with: " ").trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
    }

    /// The same text as one line, for sentences that wrap.
    static func flattened(_ text: String) -> String {
        whitespace.replacing(in: text, with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static let comments = Pattern("<!--.*?-->", [.dotMatchesLineSeparators])
    private static let invisibleElements = Pattern(
        "<(head|style|script|title|noscript)\\b[^>]*>.*?</\\1\\s*>", [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let hiddenElements = Pattern(
        "<(div|span|p|td)\\b[^>]*display\\s*:\\s*none[^>]*>.*?</\\1\\s*>", [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let cellBreaks = Pattern("</t[dh]\\s*>")
    private static let lineBreaks = Pattern("<br\\b[^>]*>|</?(?:p|div|tr|table|li|ul|h[1-6]|blockquote)\\b[^>]*>")
    private static let tags = Pattern("<[^>]*>")
    private static let spaces = Pattern(" {2,}")
    private static let whitespace = Pattern("\\s+")
    private static let entity = Pattern("&(?:#(?<decimal>\\d{1,7})|#x(?<hex>[0-9a-f]{1,6})|(?<name>[a-z]{2,8}));")
    private static let names = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "’", "lsquo": "‘",
        "ndash": "–", "mdash": "—", "bull": "•", "zwnj": "", "zwj": "", "shy": "",
    ]

    private static func decodingEntities(in text: String) -> String {
        var decoded = ""
        var position = text.startIndex
        for match in entity.matches(in: text) {
            guard let range = match.range else { continue }
            decoded += text[position..<range.lowerBound]
            let code = match["decimal"].flatMap { UInt32($0) } ?? match["hex"].flatMap { UInt32($0, radix: 16) }
            if let name = match["name"] {
                decoded += names[name.lowercased()] ?? String(text[range])
            } else if let scalar = code.flatMap(Unicode.Scalar.init) {
                decoded.unicodeScalars.append(scalar)
            }
            position = range.upperBound
        }
        return decoded + text[position...]
    }
}
