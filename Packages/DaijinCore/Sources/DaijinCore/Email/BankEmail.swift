import Foundation

/// One email while it is being read. Lives in memory only and has no way to be
/// stored: it is deliberately neither `Codable` nor printable.
public struct BankEmail: Sendable, CustomStringConvertible, CustomReflectable {
    /// The provider's identifier for the mailbox, not its address.
    public var mailbox: String
    public var messageID: String
    /// The `From` header.
    public var sender: String
    public var subject: String
    /// Gmail's own verdict on who sent this.
    public var authentication: String?
    public var plainText: String?
    public var html: String?
    public var receivedAt: Date
    var transport = PaymentObservation.Transport.gmail
    /// The bank the text names, for mail that came without its sender's address.
    var namedIssuer: Account.Issuer?

    /// An email that came through the automation or the clipboard. Nothing vouches
    /// for who sent it, so what it says always needs the user.
    init(handedOver body: String, sender: String?, subject: String?, id: String, scope: String, receivedAt: Date) {
        let isHTML = body.contains("</")
        self.init(
            mailbox: scope, messageID: id, sender: sender ?? "", subject: subject ?? "", authentication: nil,
            plainText: isHTML ? nil : body, html: isHTML ? body : nil, receivedAt: receivedAt
        )
        transport = .localMail
        if !self.sender.contains("@") {
            let named = BankName.issuers(in: isHTML ? MailText.plain(fromHTML: body) : body)
            namedIssuer = named.count == 1 ? named[0] : nil
        }
    }

    public init(
        mailbox: String,
        messageID: String,
        sender: String,
        subject: String,
        authentication: String?,
        plainText: String?,
        html: String?,
        receivedAt: Date
    ) {
        self.mailbox = mailbox
        self.messageID = messageID
        self.sender = sender
        self.subject = subject
        self.authentication = authentication
        self.plainText = plainText
        self.html = html
        self.receivedAt = receivedAt
    }

    // Printing one by accident must not put mail in a log.
    public var description: String { "BankEmail(private)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// What became of one email or SMS.
public enum AlertReading: Hashable, Sendable {
    case payment(ObservationCandidate)
    /// A card's bill, for the user to agree to.
    case bill(BillNotice)
    case ignored(IgnoredReason)
}

public typealias EmailReading = AlertReading

/// The domains each bank sends alerts from.
enum BankSender {
    static let domains: [(issuer: Account.Issuer, domain: String)] = [
        (.axis, "axisbank.com"),
        (.axis, "axis.bank.in"),
        (.hsbc, "hsbc.co.in"),
        (.hsbc, "hsbc.bank.in"),
    ]

    /// The bank behind a `From` value, judged by its address and never its name.
    static func issuer(ofFrom value: String) -> Account.Issuer? {
        let address: Substring = if let open = value.lastIndex(of: "<") {
            value[value.index(after: open)...].prefix { $0 != ">" }
        } else {
            value[...]
        }
        guard let at = address.lastIndex(of: "@") else { return nil }
        let domain = address[address.index(after: at)...].trimmingCharacters(in: .whitespaces)
        return issuer(ofDomain: domain)
    }

    static func issuer(ofDomain domain: String) -> Account.Issuer? {
        let domain = domain.lowercased()
        return domains.first { domain == $0.domain || domain.hasSuffix("." + $0.domain) }?.issuer
    }

    /// Whether Gmail confirmed the bank's own signature on this mail.
    static func isVerified(_ issuer: Account.Issuer, by authentication: String?) -> Bool {
        guard let authentication, authentication.lowercased().hasPrefix("mx.google.com") else { return false }
        return signature.matches(in: authentication).contains { match in
            match["domain"].flatMap(Self.issuer(ofDomain:)) == issuer
        }
    }

    private static let signature = Pattern("dkim=pass[^;]*?header\\.(?:i=@?|d=)(?<domain>[a-z0-9.-]+)")
}

/// Adapts one email to the parser boundary shared with SMS and paste.
public struct BankEmailParser: ObservationParsing {
    public struct Unreadable: Error {}

    public var version: String { BankEmailReader.version }
    var mail: BankEmail
    var reader: BankEmailReader

    public init(mail: BankEmail, reader: BankEmailReader = .init()) {
        self.mail = mail
        self.reader = reader
    }

    public func candidate(from text: String, receivedAt: Date, accountID: Account.ID?) throws -> ObservationCandidate? {
        var mail = mail
        mail.plainText = text
        mail.html = nil
        mail.receivedAt = receivedAt
        switch reader.read(mail) {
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
