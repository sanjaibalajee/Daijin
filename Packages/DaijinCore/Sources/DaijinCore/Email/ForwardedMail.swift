import Foundation

/// One message inside an email: the mail itself, or one forwarded within it.
struct MailSegment {
    /// The original sender as the forwarding app wrote it. `nil` for the outermost mail.
    var forwardedFrom: String?
    var subject: String?
    var text: String
}

enum ForwardedMail {
    /// Splits a body at each "forwarded message" marker. History quoted under a
    /// reply is dropped, because it describes something already reported.
    static func segments(of body: String) -> [MailSegment] {
        let marks = marker.matches(in: body).compactMap(\.range)
        guard let first = marks.first else {
            return [MailSegment(text: droppingQuotedHistory(body))]
        }
        var segments = [MailSegment(text: droppingQuotedHistory(String(body[..<first.lowerBound])))]
        for (index, mark) in marks.enumerated() {
            let end = index + 1 < marks.count ? marks[index + 1].lowerBound : body.endIndex
            segments.append(forwarded(String(body[mark.upperBound..<end])))
        }
        return segments
    }

    /// Reads the header lines a mail app writes above a forwarded message.
    private static func forwarded(_ text: String) -> MailSegment {
        // Apple Mail quotes the whole forwarded message in plain text.
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { quote.replacing(in: String($0), with: "") }
        var segment = MailSegment(forwardedFrom: "", text: "")
        var sawHeader = false
        while let line = lines.first {
            if let match = header.first(in: line) {
                sawHeader = true
                switch match["name"]?.lowercased() {
                case "from": segment.forwardedFrom = match["value"]
                case "subject": segment.subject = match["value"]
                default: break
                }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty, sawHeader || lines.count < 2 {
                break
            }
            lines.removeFirst()
        }
        segment.text = lines.joined(separator: "\n")
        return segment
    }

    private static func droppingQuotedHistory(_ text: String) -> String {
        let own = replyIntroduction.first(in: text)?.range.map { String(text[..<$0.lowerBound]) } ?? text
        return own.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix(">") }.joined(separator: "\n")
    }

    private static let marker = Pattern(
        "^[> ]*(?:begin forwarded message:|-{2,} ?(?:forwarded|original) message ?-{2,})[ ]*$",
        [.caseInsensitive, .anchorsMatchLines]
    )
    private static let header = Pattern("^\\*?(?<name>from|date|sent|subject|to|cc|reply-to):\\*?\\s*(?<value>.*)$")
    private static let quote = Pattern("^(?:> ?)+")
    private static let replyIntroduction = Pattern("^[> ]*on .{4,120} wrote:[ ]*$", [.caseInsensitive, .anchorsMatchLines])
}
