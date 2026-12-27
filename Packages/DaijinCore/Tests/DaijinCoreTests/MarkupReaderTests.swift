import Foundation
import Testing
@testable import DaijinCore

@Suite("Text from an email's HTML")
struct MarkupReaderTests {
    private func lines(_ html: String) -> [String] {
        MailText.plain(fromHTML: html).split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    @Test("Blocks become lines, cells become words, and what nobody sees is gone")
    func readable() {
        let html = """
        <html><head><title>Alert</title><style>p { color: red }</style></head><body><p>Paid INR 5</p>\
        <DIV style="display: none">INR 900 hidden</DIV><!-- INR 800 --><table><tr><td>Total</td><td>INR 5</td></tr></table>\
        Shop<br/>Tea &amp; more<script>var a = "INR 700"</script ></body></html>
        """
        #expect(lines(html) == ["Paid INR 5", "Total INR 5", "Shop", "Tea & more"])
    }

    @Test("Markup that never ends hides nothing a reader would see", arguments: [
        ("Paid INR 5<!-- INR 9", ["Paid INR 5"]), ("Paid INR 5<style>INR 9", ["Paid INR 5"]), ("INR 5 < INR 9", ["INR 5 < INR 9"]),
        ("<p style=\"display:none\">Paid INR 5", ["Paid INR 5"]), ("<head>Paid INR 5", ["Paid INR 5"]), ("<header>Paid</header> INR 5", ["Paid INR 5"]),
    ])
    func unfinished(html: String, expected: [String]) {
        #expect(lines(html) == expected)
    }

    /// Counted rather than timed, so a busy machine can't fail it.
    @Test("A mail made to be slow to read costs no more than its length", arguments: [
        "<p", "<!--", "<!-- -", "</", "<style", "<style>", "<div>", "<div style=display:none>", "<div style=display:none", "<span style=display:none></span ",
        "<head><noscript><div style=display:none><span style=display:none><td style=display:none><p style=display:none>",
        "</p                    ",
    ])
    func hostile(part: String) {
        let html = String(repeating: part, count: 60_000 / part.utf8.count)
        var reader = MarkupReader(html)
        _ = reader.read()
        // At most one look ahead for each kind of element that hides its text.
        #expect(reader.steps <= 12 * html.utf8.count)
    }

    @Test("Only the start of a very long body is read")
    func longBody() {
        #expect(MailText.plain(fromHTML: String(repeating: "a", count: MailText.largestBody + 5_000)).count == MailText.largestBody)
    }
}
