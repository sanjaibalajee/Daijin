import CoreGraphics
import Foundation
import PDFKit

/// One printed line, cut into the pieces that stand apart from each other.
struct StatementLine: Sendable {
    struct Cell: Sendable, Equatable {
        var text: String
        /// Points on a page, or the column number in a CSV.
        var minX: Double
        var maxX: Double
    }

    var page: Int?
    var number: Int
    var cells: [Cell]

    var position: String { page.map { "Page \($0), line \(number)" } ?? "Line \(number)" }
    var text: String { cells.map(\.text).joined(separator: " ") }
}

enum StatementText {
    // MARK: - CSV

    /// Reads quoted fields, doubled quotes and line breaks inside quotes.
    /// Returns `nil` for a quote that never ends, which would swallow rows.
    static func csvLines(_ text: String) -> [StatementLine]? {
        var lines: [StatementLine] = []
        var cells: [String] = []
        var field = ""
        var isQuoted = false
        var wasQuoted = false
        var number = 1
        var start = 1

        func endField() {
            cells.append(wasQuoted ? field : field.trimmingCharacters(in: .whitespaces))
            field = ""
            wasQuoted = false
        }
        func endLine() {
            endField()
            let kept = cells.enumerated().compactMap { index, text -> StatementLine.Cell? in
                let text = MailText.flattened(text)
                return text.isEmpty ? nil : .init(text: text, minX: Double(index), maxX: Double(index))
            }
            if !kept.isEmpty { lines.append(StatementLine(page: nil, number: start, cells: kept)) }
            cells = []
        }

        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if isQuoted {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        isQuoted = false
                    }
                } else {
                    if character.isNewline { number += 1 }
                    field.append(character)
                }
            } else if character == "\"", field.allSatisfy(\.isWhitespace) {
                field = ""
                isQuoted = true
                wasQuoted = true
            } else if character == "," {
                endField()
            } else if character.isNewline {
                endLine()
                number += 1
                start = number
            } else {
                field.append(character)
            }
            index += 1
        }
        guard !isQuoted else { return nil }
        endLine()
        return lines
    }

    // MARK: - PDF

    /// The text of every page as lines, using where each character stands. A page
    /// without text comes back empty.
    static func pdfPages(_ file: Data, password: String?) throws -> [[StatementLine]] {
        guard let document = PDFDocument(data: file) else { throw StatementError.damaged }
        if document.isLocked {
            guard let password, !password.isEmpty else { throw StatementError.passwordNeeded }
            guard document.unlock(withPassword: password) else { throw StatementError.wrongPassword }
        }
        guard document.pageCount > 0, document.pageCount <= 100 else { throw StatementError.damaged }
        return (0..<document.pageCount).map { index in
            document.page(at: index).map { lines(on: $0, number: index + 1) } ?? []
        }
    }

    private struct Word {
        var text: String
        var box: CGRect
    }

    /// Every word with its place. PDFKit's boxes for single characters slip after
    /// a line break, so whole words are selected and checked against the text. If
    /// they ever disagree, the page counts as one that can't be read.
    private static func words(on page: PDFPage) -> [Word] {
        guard let text = page.string else { return [] }
        let string = text as NSString
        var words: [Word] = []
        var end = 0
        for piece in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let range = string.range(of: piece, options: .literal, range: NSRange(location: end, length: string.length - end))
            guard range.location != NSNotFound, let selection = page.selection(for: range), selection.string == piece else { return [] }
            end = NSMaxRange(range)
            words.append(Word(text: piece, box: selection.bounds(for: page)))
        }
        return words
    }

    private static func lines(on page: PDFPage, number: Int) -> [StatementLine] {
        // Top to bottom, then gather what stands at the same height.
        var rows: [[Word]] = []
        for word in words(on: page).sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first, abs(first.box.midY - word.box.midY) < min(first.box.height, word.box.height) * 0.5 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        return rows.enumerated().map { offset, row in
            StatementLine(page: number, number: offset + 1, cells: cells(row.sorted { $0.box.minX < $1.box.minX }))
        }
    }

    /// A gap about as wide as a line is tall separates two columns. A smaller one
    /// separates two words.
    private static func cells(_ words: [Word]) -> [StatementLine.Cell] {
        var cells: [StatementLine.Cell] = []
        for word in words {
            if let last = cells.last, word.box.minX - last.maxX <= word.box.height * 0.8 {
                cells[cells.count - 1].text += " " + word.text
                cells[cells.count - 1].maxX = max(last.maxX, word.box.maxX)
            } else {
                cells.append(.init(text: word.text, minX: word.box.minX, maxX: word.box.maxX))
            }
        }
        return cells
    }
}

/// An amount as a statement prints it, with the side it was marked for.
struct StatementAmount: Equatable {
    enum Side { case debit, credit }

    /// Never negative. `isNegative` keeps a printed minus sign.
    var minor: Int64
    var side: Side?
    var isNegative = false

    /// Accepts only a cell that is an amount and nothing else. A bare whole number
    /// could be a reference, a count or a year, so it only passes where the
    /// column already says it is an amount.
    init?(_ text: String, isBareAllowed: Bool = false) {
        var rest = text.trimmingCharacters(in: .whitespaces)
        if let mark = Self.trailingMark(rest) {
            side = mark.side
            rest = mark.rest
        } else {
            side = nil
        }
        if rest.hasPrefix("("), rest.hasSuffix(")") {
            rest = "-" + rest.dropFirst().dropLast()
        }
        guard rest.contains(where: \.isNumber), let money = Money.parseINR(rest) else { return nil }
        let looksLikeMoney = rest.contains { ".,₹".contains($0) } || rest.contains(where: \.isLetter) || side != nil
        // Beyond this it is a reference that slipped into a money column.
        guard looksLikeMoney || isBareAllowed, abs(money.minorUnits) <= 1_000_000_000_000_00 else { return nil }
        isNegative = money.minorUnits < 0
        minor = abs(money.minorUnits)
    }

    static func side(_ text: String) -> Side? {
        switch StatementLabels.normalized(text) {
        case "dr", "debit", "d": .debit
        case "cr", "credit", "c": .credit
        default: nil
        }
    }

    private static func trailingMark(_ text: String) -> (rest: String, side: Side)? {
        let lower = text.lowercased()
        for (mark, side) in [("dr.", Side.debit), ("cr.", .credit), ("dr", .debit), ("cr", .credit)] where lower.hasSuffix(mark) {
            let rest = text.dropLast(mark.count).trimmingCharacters(in: .whitespaces)
            guard rest.last?.isNumber == true else { return nil }
            return (rest, side)
        }
        return nil
    }
}
