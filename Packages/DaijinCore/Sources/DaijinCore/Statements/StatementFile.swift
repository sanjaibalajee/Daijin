import CryptoKit
import Foundation

/// Reads a statement the user chose. Everything happens in memory: the file, its
/// text and its password are gone when this returns.
///
/// Each printed line is either understood, known to be unimportant, or reported
/// as unread. Nothing that looks like money is dropped quietly.
public struct StatementFile: StatementReading {
    static let largestText = 3_000_000

    public init() {}

    public func read(_ file: Data, password: String? = nil, now: Date = .now) throws -> StatementReadout {
        guard file.count <= 20_000_000 else { throw StatementError.tooLarge }
        let isPDF = file.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
        // The two Excel containers.
        if !isPDF, file.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) || file.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            throw StatementError.spreadsheet
        }
        // Read as text, a file takes many times its size in memory. Years of rows
        // are well under this.
        guard isPDF || file.count <= Self.largestText else { throw StatementError.tooLarge }
        let pages: [[StatementLine]]
        if isPDF {
            pages = try StatementText.pdfPages(file, password: password)
            guard pages.contains(where: { !$0.isEmpty }) else { throw StatementError.noText }
        } else {
            guard let text = Self.decoded(file), let lines = StatementText.csvLines(text) else { throw StatementError.damaged }
            pages = [lines]
        }
        var table = try StatementTable(pages: pages, isPDF: isPDF)
        let fingerprint = SHA256.hash(data: file).map { String(format: "%02x", $0) }.joined()
        return try table.readout(fingerprint: fingerprint, now: now)
    }

    private static func decoded(_ file: Data) -> String? {
        if file.starts(with: [0xFF, 0xFE]) || file.starts(with: [0xFE, 0xFF]) { return String(data: file, encoding: .utf16) }
        let text = String(data: file, encoding: .utf8) ?? String(data: file, encoding: .windowsCP1252)
        guard let text, !text.contains("\0") else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

/// Walks the lines once, keeping what it understood and where it didn't.
private struct StatementTable {
    private struct Place {
        var column: StatementLabels.Column
        var minX: Double
        var maxX: Double
    }

    private struct RawRow {
        var position: String
        var page: Int?
        var line: Int
        var date: String
        var details: String
        var reference: String?
        var minor: Int64
        var isDebit: Bool
        var balance: Int64?
    }

    let isPDF: Bool
    let layout: StatementLayout

    private var places: [Place] = []
    private var rows: [RawRow] = []
    private var unread: [UnreadPlace] = []
    private var totals = StatementTotals()
    private var period: ClosedRange<Date>?
    private var digits: String?
    private var isInTable = false
    private var printedPages: Set<Int> = []
    private var printedPageCount: Int?
    private var waitingLabels: [(label: StatementLabels.Label, cell: StatementLine.Cell)] = []

    init(pages: [[StatementLine]], isPDF: Bool) throws {
        self.isPDF = isPDF
        layout = try Self.layout(of: pages, isPDF: isPDF)
        for (index, lines) in pages.enumerated() {
            var isKnownPage = false
            // Columns carry over: a later page may not repeat its header.
            isInTable = isInTable && !places.isEmpty
            for line in lines where try take(line) { isKnownPage = true }
            waitingLabels = []
            if isPDF, !isKnownPage, !Self.isTerms(lines) {
                unread.append(UnreadPlace(position: "Page \(index + 1)", reason: .page))
            }
        }
        if let count = printedPageCount, count <= 200 {
            for page in 1...max(count, 1) where !printedPages.contains(page) {
                unread.append(UnreadPlace(position: "Page \(page)", reason: .missingPage))
            }
        }
    }

    // MARK: - Which statement is this

    private static func layout(of pages: [[StatementLine]], isPDF: Bool) throws -> StatementLayout {
        let lines = pages.flatMap { $0 }
        guard let start = lines.firstIndex(where: { header($0) != nil }), let places = header(lines[start]) else {
            throw bank(in: lines, isPDF: isPDF) ?? StatementError.unknownLayout
        }
        // Rows can name any bank, so only what stands outside the table counts.
        let around = lines[..<start] + lines[start...].filter { line in line.cells.first.map { !startsWithDate($0.text) } ?? true }
        if let problem = bank(in: Array(around), isPDF: isPDF) { throw problem }
        if let other = around.first(where: { StatementLabels.normalized($0.cells[0].text) == "currency" })?.cells.dropFirst().first,
           StatementLabels.normalized(other.text) != "inr" { throw StatementError.otherCurrency }

        let columns = Set(places.map(\.column))
        let mentionsCard = around.contains { line in
            line.cells.contains { cell in
                let text = StatementLabels.normalized(cell.text)
                return text.contains("credit card") || text.hasPrefix("card n") || StatementLabels.label(cell.text, isCard: true) == .closing && text != "closing balance"
            }
        }
        if columns.isSuperset(of: [.debit, .credit, .balance]) { return isPDF ? .hsbcAccountPDF : .axisAccountCSV }
        if columns.contains(.amount), !columns.contains(.balance), mentionsCard, isPDF || columns.contains(.side) {
            return isPDF ? .hsbcCardPDF : .axisCardCSV
        }
        throw StatementError.unknownLayout
    }

    private static let otherBanks = Pattern("\\b(hdfc|icici|state bank of india|sbi card|kotak|idfc|yes bank|indusind|rbl bank|american express|citibank|canara|bank of baroda|punjab national|union bank|federal bank|au small finance)\\b")

    /// The reason to refuse, going by the bank the file names.
    private static func bank(in lines: [StatementLine], isPDF: Bool) -> StatementError? {
        let text = lines.prefix(400).map(\.text).joined(separator: "\n").lowercased()
        let isHSBC = text.contains("hsbc") || text.contains("hongkong and shanghai")
        let isAxis = text.contains("axis bank")
        if isPDF { return isHSBC ? nil : isAxis ? .axisPDF : .unknownBank }
        if isHSBC { return .unknownLayout }
        return !isAxis && !otherBanks.matches(in: text).isEmpty ? .unknownBank : nil
    }

    private static func header(_ line: StatementLine) -> [Place]? {
        let places = line.cells.compactMap { cell in
            StatementLabels.column(cell.text).map { Place(column: $0, minX: cell.minX, maxX: cell.maxX) }
        }
        let columns = Set(places.map(\.column))
        guard columns.count == places.count, columns.isSuperset(of: [.date, .details]) else { return nil }
        guard columns.contains(.amount) != columns.isSuperset(of: [.debit, .credit]) else { return nil }
        return places
    }

    private static let termsHeadings = Pattern("\\b(terms (and|&) conditions|important information|important messages?|important notice|schedule of charges|how to pay|this page is intentionally left blank)\\b")

    /// A page of small print. It must not hold anything that looks like a row.
    private static func isTerms(_ lines: [StatementLine]) -> Bool {
        !lines.contains(where: looksLikeRow) && lines.contains { !termsHeadings.matches(in: $0.text).isEmpty }
    }

    // MARK: - One line

    /// Returns whether the line was understood.
    private mutating func take(_ line: StatementLine) throws -> Bool {
        notePageNumber(line)
        if let places = Self.header(line) {
            self.places = places
            isInTable = true
            waitingLabels = []
            return true
        }
        if !waitingLabels.isEmpty {
            let labels = waitingLabels
            waitingLabels = []
            if takeAmounts(line, under: labels) { return true }
        }
        if isInTable, let first = line.cells.first, Self.startsWithDate(first.text) {
            takeRow(line)
            return true
        }
        if takeLabels(line) { return true }
        if isInTable, let last = rows.indices.last, rows[last].page == line.page, rows[last].line == line.number - 1, isDetailsOnly(line) {
            rows[last].details += " " + line.text
            rows[last].line = line.number
            return true
        }
        if Self.looksLikeRow(line) || hasFigure(line) || isInTable && line.cells.contains(where: { amount($0) != nil }) {
            unread.append(UnreadPlace(position: line.position, reason: .row))
        }
        return false
    }

    private func amount(_ cell: StatementLine.Cell) -> StatementAmount? { StatementAmount(cell.text) }

    private var numericPlaces: [Place] { places.filter { [.amount, .debit, .credit, .balance].contains($0.column) } }

    /// A number standing in a money column, even one too bare to be an amount
    /// anywhere else.
    private func hasFigure(_ line: StatementLine) -> Bool {
        let places = numericPlaces
        return line.cells.contains { cell in
            guard cell.text.contains(where: \.isNumber) else { return false }
            guard isPDF else { return places.contains { $0.minX == cell.minX } }
            return isInTable && !cell.text.contains(where: \.isLetter) && places.contains { cell.maxX >= $0.minX && cell.minX <= $0.maxX }
        }
    }

    private static let months = "jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|may|june?|july?|aug(ust)?|sept?(ember)?|oct(ober)?|nov(ember)?|dec(ember)?"
    private static let date = Pattern("^(?<date>\\d{4}[-/]\\d{1,2}[-/]\\d{1,2}|\\d{1,2}[-/ .]?(\\d{1,2}|\(months))([-/ .,'’]+\\d{4}|[-/ .,'’]*\\d{2}|[-/ .,'’]*\\d{4})?)(?=\\s|$)")
    private static let anyDate = Pattern("\\b(\\d{4}[-/]\\d{1,2}[-/]\\d{1,2}|\\d{1,2}[-/ .]?(\\d{1,2}|\(months))[-/ .,'’]+(\\d{4}|\\d{2}))\\b")
    private static let pageNumber = Pattern("\\bpage\\s*(no\\.?)?\\s*:?\\s*(?<page>\\d{1,3})\\s*(of|/)\\s*(?<count>\\d{1,3})\\b")

    /// The date a cell starts with, when its month can be one.
    private static func leadingDate(_ text: String) -> String? {
        guard let match = date.matches(in: text).first, var found = match["date"] else { return nil }
        // In "15 DEC 24 SEVEN" the 24 belongs to the shop, not to the date.
        let pieces = found.split(separator: " ")
        if found.count < text.count, pieces.count > 1, let last = pieces.last, last.count == 2, last.allSatisfy(\.isNumber),
           pieces.dropLast().contains(where: { $0.contains(where: \.isLetter) }) {
            found = pieces.dropLast().joined(separator: " ")
        }
        let letters = found.filter(\.isLetter)
        if !letters.isEmpty { return BankDate.month(named: letters) == nil ? nil : found }
        // Digits alone need separators, or "12 34" would be a date.
        return found.contains { "-/.".contains($0) } ? found : nil
    }

    private static func startsWithDate(_ text: String) -> Bool { leadingDate(text) != nil }

    private static func looksLikeRow(_ line: StatementLine) -> Bool {
        line.cells.contains { startsWithDate($0.text) } && line.cells.contains { StatementAmount($0.text) != nil }
    }

    private mutating func notePageNumber(_ line: StatementLine) {
        guard let match = Self.pageNumber.matches(in: line.text).first,
              let page = match["page"].flatMap(Int.init), let count = match["count"].flatMap(Int.init), page <= count
        else { return }
        printedPages.insert(page)
        printedPageCount = max(count, printedPageCount ?? 0)
    }

    private func isDetailsOnly(_ line: StatementLine) -> Bool {
        guard let details = places.first(where: { $0.column == .details }) else { return false }
        guard isPDF else { return line.cells.count == 1 && line.cells[0].minX == details.minX }
        let next = places.filter { $0.minX > details.maxX }.map(\.minX).min() ?? .infinity
        return line.cells.allSatisfy { $0.minX > details.minX - 6 && $0.maxX < next && amount($0) == nil }
    }

    // MARK: - Totals and period

    private mutating func takeLabels(_ line: StatementLine) -> Bool {
        var found = false
        var waiting: [(StatementLabels.Label, StatementLine.Cell)] = []
        var index = 0
        while index < line.cells.count {
            let cell = line.cells[index]
            index += 1
            // "Statement period: 01/11/2026 to 30/11/2026" may be a single cell.
            let parts = cell.text.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            // A colon can also be a cell of its own.
            guard let name = parts.first, let label = StatementLabels.label(name, isCard: layout.isCard) else { continue }
            found = true
            var values = parts.count == 2 && !parts[1].isEmpty ? [parts[1]] : []
            while index < line.cells.count, line.cells[index].text == ":" { index += 1 }
            while index < line.cells.count, StatementLabels.label(line.cells[index].text, isCard: layout.isCard) == nil,
                  !line.cells[index].text.contains(": ") {
                values.append(line.cells[index].text)
                index += 1
            }
            if values.isEmpty { waiting.append((label, cell)) } else { note(label, values) }
        }
        if waiting.count == line.cells.count { waitingLabels = waiting }
        if found, !waiting.isEmpty || !isInTable { return true }
        // The table is over once its totals begin.
        if found { isInTable = false }
        return found
    }

    /// A box of labels with the amounts on the line below.
    private mutating func takeAmounts(_ line: StatementLine, under labels: [(label: StatementLabels.Label, cell: StatementLine.Cell)]) -> Bool {
        guard line.cells.count == labels.count, line.cells.allSatisfy({ !$0.text.isEmpty && $0.text.contains(where: \.isNumber) }) else { return false }
        for (cell, label) in zip(line.cells, labels) { note(label.label, [cell.text]) }
        return true
    }

    private mutating func note(_ label: StatementLabels.Label, _ values: [String]) {
        let amounts = values.compactMap { StatementAmount($0, isBareAllowed: !isPDF) }
        func balance() -> Int64? {
            guard amounts.count == 1 else { return nil }
            let isCredit = amounts[0].side == .credit
            let isDebit = amounts[0].side == .debit
            // Owing money is the normal state of a card, and of nothing else.
            let isOwed = layout.isCard ? !(isCredit || amounts[0].isNegative) : isDebit || amounts[0].isNegative
            return isOwed ? -amounts[0].minor : amounts[0].minor
        }
        func keep(_ value: Int64?, _ path: WritableKeyPath<StatementTotals, Int64?>) {
            guard let value else { return }
            if let known = totals[keyPath: path], known != value { totals.isContradictory = true }
            totals[keyPath: path] = totals[keyPath: path] ?? value
        }
        switch label {
        case .opening: keep(balance(), \.openingMinor)
        case .closing: keep(balance(), \.closingMinor)
        case .brought: if totals.openingMinor == nil, rows.isEmpty { totals.openingMinor = balance() }
        case .carried, .unrelated, .statementDate: break
        case .total(let groups):
            guard amounts.count == 1 else { break }
            if let known = totals.printed.first(where: { $0.groups == groups }) {
                if known.amountMinor != amounts[0].minor { totals.isContradictory = true }
            } else {
                totals.printed.append(.init(groups: groups, amountMinor: amounts[0].minor))
            }
        case .rowCount:
            if values.count == 1 { totals.rowCount = Int(values[0]) }
        case .period:
            let found = Self.anyDate.matches(in: values.joined(separator: " to "))
            let text = values.joined(separator: " to ")
            let days = found.compactMap { $0.range.flatMap { BankDate.day(from: String(text[$0])) } }
            if days.count == 2, days[0] <= days[1] {
                if let period, period != days[0]...days[1] { totals.isContradictory = true }
                period = period ?? days[0]...days[1]
            }
        case .digits:
            guard let value = values.first else { break }
            let last = String(value.filter { !$0.isWhitespace }.suffix(4))
            if Account.isValidLastFour(last) { digits = digits ?? last }
        }
    }

    // MARK: - Rows

    private mutating func takeRow(_ line: StatementLine) {
        func skip(_ reason: UnreadPlace.Reason) { unread.append(UnreadPlace(position: line.position, reason: reason)) }
        guard let date = Self.leadingDate(line.cells[0].text) else { return skip(.date) }

        var amounts: [StatementLabels.Column: StatementAmount] = [:]
        var side: StatementAmount.Side?
        var reference: String?
        var details = [String(line.cells[0].text.dropFirst(date.count)).trimmingCharacters(in: .whitespaces)]
        let numeric = numericPlaces

        for cell in line.cells.dropFirst() {
            if isPDF {
                if let amount = amount(cell) {
                    guard let column = nearest(cell, among: numeric), amounts[column] == nil else { return skip(.amount) }
                    amounts[column] = amount
                } else if let mark = StatementAmount.side(cell.text) {
                    side = mark
                } else if let place = places.first(where: { $0.column == .reference }), cell.minX < place.maxX + 6, cell.maxX > place.minX - 6 {
                    reference = cell.text
                } else {
                    details.append(cell.text)
                }
                continue
            }
            switch places.first(where: { $0.minX == cell.minX })?.column {
            case let column? where [.amount, .debit, .credit, .balance].contains(column):
                if ["-", "--"].contains(cell.text) { continue }
                guard let amount = StatementAmount(cell.text, isBareAllowed: true) else { return skip(.amount) }
                amounts[column] = amount
            case .side:
                guard let mark = StatementAmount.side(cell.text) else { return skip(.direction) }
                side = mark
            case .details: details.append(cell.text)
            case .reference: reference = cell.text
            case .date, nil: break
            default: break
            }
        }
        let text = details.filter { !$0.isEmpty }.joined(separator: " ")
        let balance = amounts[.balance].map { $0.side == .debit || $0.isNegative ? -$0.minor : $0.minor }

        // A balance printed as a row of its own.
        if let label = StatementLabels.label(text, isCard: layout.isCard), [.opening, .closing, .brought, .carried].contains(label) {
            let value = line.cells.dropFirst().filter { StatementAmount($0.text, isBareAllowed: !isPDF) != nil }.map(\.text)
            return note(label, Array(value.suffix(1)))
        }

        let minor: Int64
        let isDebit: Bool
        if let amount = amounts[.amount] {
            guard !amount.isNegative, side == nil || amount.side == nil || side == amount.side else { return skip(.direction) }
            minor = amount.minor
            switch side ?? amount.side {
            case .debit: isDebit = true
            case .credit: isDebit = false
            // HSBC marks credits on a card and leaves purchases bare.
            case nil where layout == .hsbcCardPDF: isDebit = true
            case nil: return skip(.direction)
            }
        } else {
            let debit = amounts[.debit].flatMap { $0.minor == 0 ? nil : $0 }
            let credit = amounts[.credit].flatMap { $0.minor == 0 ? nil : $0 }
            guard (debit == nil) != (credit == nil), let found = debit ?? credit else { return skip(.amount) }
            isDebit = debit != nil
            guard !found.isNegative, found.side == nil || (found.side == .debit) == isDebit else { return skip(.direction) }
            minor = found.minor
        }
        // Nothing moved, so there is nothing to lose.
        guard minor > 0 else { return }
        guard minor <= EntryDraft.largestAmount.minorUnits else { return skip(.amount) }
        rows.append(RawRow(
            position: line.position, page: line.page, line: line.number, date: date, details: text,
            reference: reference, minor: minor, isDebit: isDebit, balance: balance
        ))
    }

    /// The column a printed amount belongs to, or `nil` when two fit equally.
    private func nearest(_ cell: StatementLine.Cell, among places: [Place]) -> StatementLabels.Column? {
        func distance(_ place: Place) -> Double {
            if cell.maxX >= place.minX, cell.minX <= place.maxX { return 0 }
            return min(abs(cell.minX - place.maxX), abs(cell.maxX - place.minX))
        }
        let ranked = places.map { ($0.column, distance($0)) }.sorted { $0.1 < $1.1 }
        guard let best = ranked.first, best.1 < 60 else { return nil }
        if ranked.count > 1, ranked[1].1 - best.1 < 4 { return nil }
        return best.0
    }

    // MARK: - Result

    mutating func readout(fingerprint: String, now: Date) throws -> StatementReadout {
        guard !rows.isEmpty || !unread.isEmpty || totals.closingMinor != nil else { throw StatementError.noRows }
        var result: [StatementRow] = []
        for row in rows {
            guard let day = day(of: row.date) else {
                unread.append(UnreadPlace(position: row.position, reason: .date))
                continue
            }
            // A card lists the day of purchase, which may precede the period.
            if let period, day > period.upperBound || BankDate.days(from: day, to: period.lowerBound) > (layout.isCard ? 7 : 0) {
                unread.append(UnreadPlace(position: row.position, reason: .outsidePeriod))
            }
            let meaning = StatementMeaning(details: row.details, reference: row.reference, isDebit: row.isDebit, isCard: layout.isCard)
            result.append(StatementRow(
                position: row.position,
                group: meaning.group,
                candidate: ObservationCandidate(
                    source: .statement, transport: .file, sourceScope: fingerprint, sourceItemID: String(result.count + 1),
                    referenceKind: meaning.reference?.kind, referenceValue: meaning.reference?.value,
                    accountID: nil, kind: meaning.kind, paymentMethod: meaning.method,
                    amount: .inr(paise: row.isDebit ? -row.minor : row.minor), merchantText: meaning.name, status: .posted,
                    eventAt: BankDate.noon(of: day), isEventTimeExact: false, receivedAt: now, parserVersion: layout.version,
                    needsCheck: meaning.isUncertain || !StatementLayout.proven.contains(layout)
                ),
                balanceMinor: row.balance
            ))
        }
        return StatementReadout(
            layout: layout, fingerprint: fingerprint, digits: digits, period: period, rows: result, totals: totals, unread: unread
        )
    }

    /// A date without a year belongs to the year that puts it in the period.
    private func day(of text: String) -> Date? {
        if let day = BankDate.day(from: text) { return day }
        let letters = text.filter(\.isLetter)
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard let period, let day = numbers.first, let month = BankDate.month(named: letters) else { return nil }
        if numbers.count == 2 { return BankDate.date(year: numbers[1] < 100 ? 2000 + numbers[1] : numbers[1], month: month, day: day) }
        guard numbers.count == 1 else { return nil }
        let years = Set([period.lowerBound, period.upperBound].map { BankDate.calendar.component(.year, from: $0) })
        let days = years.compactMap { BankDate.date(year: $0, month: month, day: day) }
        return days.first { period.contains($0) } ?? days.min { abs($0.timeIntervalSince(period.lowerBound)) < abs($1.timeIntervalSince(period.lowerBound)) }
    }
}
