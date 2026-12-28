import Foundation

/// One bank SMS while it is being read. Lives in memory only and has no way to
/// be stored: it is deliberately neither `Codable` nor printable.
public struct BankMessage: Sendable, CustomStringConvertible, CustomReflectable {
    public var text: String
    /// The header it came from, when the automation passed one on.
    public var sender: String?
    /// When it reached Daijin, which says little about when it was paid.
    public var receivedAt: Date

    public init(text: String, sender: String?, receivedAt: Date) {
        self.text = text
        self.sender = sender
        self.receivedAt = receivedAt
    }

    public var description: String { "BankMessage(private)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The bank a text or an SMS header names.
enum BankName {
    private static let names: [(issuer: Account.Issuer, text: Pattern, header: String)] = [
        (.axis, Pattern("\\baxis\\s?(?:bank|bk)?\\b"), "AXIS"),
        (.hsbc, Pattern("\\bhsbc\\b"), "HSBC"),
    ]

    static func issuers(in text: String) -> [Account.Issuer] {
        // "shop@axisbank" is where the money went, not whose message this is.
        let text = upiID.replacing(in: text, with: " ")
        return names.filter { $0.text.isFound(in: text) }.map(\.issuer)
    }

    private static let upiID = Pattern("[a-z0-9._-]+@[a-z][a-z0-9]*\\b(?!\\.[a-z])")

    enum Header: Equatable {
        case bank(Account.Issuer)
        /// India's telecom rules mark adverts with "-P".
        case promotion
        /// Someone's phone, whatever it claims to be.
        case person
        case unknown
    }

    static func header(_ sender: String) -> Header {
        let sender = sender.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if sender.count(where: \.isNumber) >= 7 || sender.contains("@") { return .person }
        if promotion.isFound(in: sender) { return .promotion }
        return names.first { sender.contains($0.header) }.map { .bank($0.issuer) } ?? .unknown
    }

    private static let promotion = Pattern("^[A-Z]{2}-[A-Z0-9]+-P$")
}

/// Adapts one SMS to the parser boundary shared with email and paste.
public struct BankMessageParser: ObservationParsing {
    public struct Unreadable: Error {}

    public var version: String { BankMessageReader.version }
    var sender: String?
    var reader: BankMessageReader

    public init(sender: String? = nil, reader: BankMessageReader = .init()) {
        self.sender = sender
        self.reader = reader
    }

    public func candidate(from text: String, receivedAt: Date, accountID: Account.ID?) throws -> ObservationCandidate? {
        switch reader.read(BankMessage(text: text, sender: sender, receivedAt: receivedAt)) {
        case .payment(var candidate):
            candidate.accountID = accountID
            return candidate
        case .ignored(.unreadable):
            throw Unreadable()
        case .ignored, .bill:
            return nil
        }
    }
}
