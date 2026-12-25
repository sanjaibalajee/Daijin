import Foundation

/// The statements Daijin can read. One case per bank, product and file type:
/// a card file says nothing about how the same bank prints a savings account.
public enum StatementLayout: String, Codable, Sendable, CaseIterable {
    case axisCardCSV = "axis.card.csv"
    case hsbcCardPDF = "hsbc.card.pdf"
    case axisAccountCSV = "axis.account.csv"
    case hsbcAccountPDF = "hsbc.account.pdf"

    /// Layouts a redacted real statement has passed. Until one is listed here,
    /// everything read with it waits for the user's check.
    static let proven: Set<StatementLayout> = []

    public var issuer: Account.Issuer {
        switch self {
        case .axisCardCSV, .axisAccountCSV: .axis
        case .hsbcCardPDF, .hsbcAccountPDF: .hsbc
        }
    }

    public var isCard: Bool { self == .axisCardCSV || self == .hsbcCardPDF }
    /// Kept with every row, so a better reader can be told from this one.
    public var version: String { "\(rawValue)/1" }
    public var title: String { "\(issuer == .axis ? "Axis" : "HSBC") \(isCard ? "card" : "account") statement" }

    public init?(version: String) {
        self.init(rawValue: String(version.prefix { $0 != "/" }))
    }
}

/// Why a file can't be read at all. Never says what the file contained.
public enum StatementError: Error, Hashable, Sendable {
    case passwordNeeded
    case wrongPassword
    case damaged
    /// Pages that are pictures.
    case noText
    case spreadsheet
    case axisPDF
    case unknownBank
    case unknownLayout
    case otherCurrency
    case tooLarge
    case noRows
    case alreadyImported(Date)
    /// A card statement for a bank account, or the other way round.
    case wrongAccountKind(needsCard: Bool)
    case wrongBank(Account.Issuer)
}

extension StatementError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .passwordNeeded: "This PDF needs its password."
        case .wrongPassword: "That password didn’t open the PDF."
        case .damaged: "This file can’t be opened. Download it from the bank again."
        case .noText: "This PDF only contains pictures of pages. Download the original from the bank."
        case .spreadsheet: "Daijin can’t read Excel files. Download the statement as CSV."
        case .axisPDF: "Daijin reads Axis statements as CSV, not PDF."
        case .unknownBank: "Daijin reads statements from Axis Bank and HSBC India only."
        case .unknownLayout: "Daijin doesn’t know this statement’s layout, so nothing was read."
        case .otherCurrency: "This statement isn’t in rupees."
        case .tooLarge: "This file is too large to be a statement."
        case .noRows: "There are no payments in this statement."
        case .alreadyImported(let date):
            "You already imported this file on \(date.formatted(.dateTime.day().month().year()))."
        case .wrongBank(let issuer): "This statement is from \(issuer.shortName). Choose an account there."
        case .wrongAccountKind(let needsCard):
            needsCard ? "This is a credit card statement. Choose a card." : "This is a bank account statement. Choose a bank account."
        }
    }
}

/// Part of a file that couldn't be read. Holds a place, never the content.
public struct UnreadPlace: Hashable, Codable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case row, date, amount, direction, outsidePeriod, page, missingPage
    }

    /// "Line 12" or "Page 2, line 14".
    public var position: String
    public var reason: Reason
}

/// What the statement itself prints. Balances are from the user's side, so money
/// owed on a card is negative.
public struct StatementTotals: Hashable, Codable, Sendable {
    /// The groups a printed total can cover.
    public enum Group: String, Codable, Sendable, CaseIterable {
        case purchases, cash, fees, interest, payments, credits
    }

    public struct Printed: Hashable, Codable, Sendable {
        public var groups: Set<Group>
        /// Always positive.
        public var amountMinor: Int64
    }

    public var openingMinor: Int64?
    public var closingMinor: Int64?
    public var printed: [Printed] = []
    public var rowCount: Int?
    /// The same total printed twice with different amounts.
    public var isContradictory = false

    static let debits: Set<Group> = [.purchases, .cash, .fees, .interest]
}

/// One line of money on a statement.
public struct StatementRow: Hashable, Codable, Sendable {
    public var position: String
    public var group: StatementTotals.Group
    public var candidate: ObservationCandidate
    /// The balance printed after this row.
    public var balanceMinor: Int64?
}
