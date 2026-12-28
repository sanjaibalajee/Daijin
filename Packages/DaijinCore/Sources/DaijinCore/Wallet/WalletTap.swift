import Foundation

/// One Apple Pay tap as Shortcuts reported it, reduced to parsed fields. The
/// original text and the card label are gone once this exists.
///
/// The label and any digits in it never choose an account. The user did that
/// when setting up the automation.
public struct WalletTap: Hashable, Codable, Sendable, Identifiable, CustomStringConvertible {
    public static let version = "wallet-1"

    /// Made on this iPhone when the tap was saved, so the same file can't be
    /// added twice. Apple gives no ID that would reveal a second delivery.
    public var id: String
    /// The card chosen in Daijin at that moment.
    public var accountID: Account.ID?
    /// `nil` when missing or unclear. Never zero.
    public var amount: Money?
    public var merchantText: String
    /// The bank the card label names, only ever used to notice a mismatch.
    public var labelIssuer: Account.Issuer?
    public var eventAt: Date
    public var receivedAt: Date

    public init(
        id: String = UUID().uuidString,
        amountText: String?,
        merchantText: String?,
        cardLabel: String?,
        time: Date?,
        receivedAt: Date,
        accountID: Account.ID? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.receivedAt = receivedAt
        amount = amountText.flatMap(Self.rupees)
        self.merchantText = MerchantText.clean(merchantText ?? "")
        let label = cardLabel ?? ""
        labelIssuer = Self.issuers.first { $0.name.isFound(in: label) }?.issuer
        // The automation runs at the till. A time far from now is some other date.
        let plausible = receivedAt - 86_400...receivedAt + 300
        eventAt = time.flatMap { plausible.contains($0) ? $0 : nil } ?? receivedAt
    }

    // Printing one by accident must not put a purchase in a log.
    public var description: String { "WalletTap(private)" }

    private static let issuers: [(issuer: Account.Issuer, name: Pattern)] = [
        (.axis, Pattern("\\baxis\\b")), (.hsbc, Pattern("\\bhsbc\\b")),
    ]

    private static let digits = "\\d[\\d,]*(?:\\.\\d{1,2})?"
    private static let rupeeAmount = Pattern("^(?:(?:₹|INR|Rs\\.?)\\s*(?<lead>\(digits))|(?<trail>\(digits))\\s*(?:INR|₹))$")

    /// Only an amount that says it is rupees, exactly. A bare number, a sign or
    /// another currency needs the user.
    private static func rupees(_ text: String) -> Money? {
        guard
            let match = rupeeAmount.first(in: MailText.flattened(MailText.tidy(text))),
            let money = (match["lead"] ?? match["trail"]).flatMap(Money.parseINR),
            money.minorUnits > 0, money.minorUnits <= EntryDraft.largestAmount.minorUnits
        else { return nil }
        return money
    }

    /// Everything known about this tap, for an account and an amount.
    func candidate(amount: Money, account: Account?) -> ObservationCandidate {
        ObservationCandidate(
            source: .wallet,
            transport: .shortcut,
            sourceScope: LedgerStore.walletScope,
            sourceItemID: id,
            accountID: account?.id,
            accountHint: account == nil ? AccountHint(issuer: .other, instrument: .card, digits: "") : nil,
            paymentMethod: .applePay,
            amount: Money(minorUnits: -amount.minorUnits, currencyCode: amount.currencyCode),
            merchantText: merchantText,
            status: .provisional,
            eventAt: eventAt,
            receivedAt: receivedAt,
            parserVersion: Self.version,
            needsCheck: contradicts(account)
        )
    }

    /// The label names another bank than the chosen card's. The user picked the
    /// card, so the tap stays there, but it is worth a look.
    private func contradicts(_ account: Account?) -> Bool {
        guard let labelIssuer, let issuer = account?.issuer, issuer != .other else { return false }
        return labelIssuer != issuer
    }
}
