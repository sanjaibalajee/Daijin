import Foundation

/// One notification while it is being read. Lives in memory only and has no way
/// to be stored: it is deliberately neither `Codable` nor printable.
public struct PaymentNotice: Sendable, CustomStringConvertible, CustomReflectable {
    var title: String
    /// Everything it said, one part per line. Shortcuts may hand over the parts
    /// one by one, all in one text, or both.
    var text: String
    /// The app it came from, when the automation passed one on.
    var app: String?
    /// When it reached this iPhone, which says little about when it was paid.
    var receivedAt: Date

    public init(title: String? = nil, subtitle: String? = nil, body: String? = nil, app: String? = nil, receivedAt: Date) {
        self.title = MailText.tidy(title ?? "")
        self.app = app
        self.receivedAt = receivedAt
        let body = MailText.tidy(body ?? "")
        let known = MailText.flattened(body).lowercased()
        let above = [self.title, MailText.tidy(subtitle ?? "")].filter { part in
            !part.isEmpty && !known.hasPrefix(MailText.flattened(part).lowercased())
        }
        text = (above + [body]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public var description: String { "PaymentNotice(private)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }

    /// Who it is from, as an SMS header would say it. The Messages app shows the
    /// sender as the title, so a friend's text is refused here as well.
    var sender: String? {
        if Self.phoneNumber.isFound(in: title) || BankName.header(title) == .promotion { return title }
        return app.flatMap { if case .bank = BankName.header($0) { $0 } else { nil } }
    }

    private static let phoneNumber = Pattern("^[+\\d][\\d\\s()-]{6,}$")
}

/// Reads what Wallet says about a payment on one of its cards.
///
/// Apple documents neither the wording nor the order, so nothing here relies on
/// a layout: the words are taken apart, and only an amount that stands by itself
/// or in a plain sentence counts. Anything else goes to Review without a figure.
public struct WalletNoticeReader: Sendable {
    public static let version = "wallet-notice-1"
    /// For one that also showed the card's number, and so knows which card paid.
    static let namedCardVersion = version + ".card"
    /// Set once a redacted real notification reads correctly. Until then every
    /// payment read here waits for the user.
    public static let isProven = false

    /// The same for an observation `o` in the ledger.
    static let isNotice = "(o.source = 'notification' AND o.parserVersion IN ('\(version)', '\(namedCardVersion)'))"

    static func reads(_ parserVersion: String) -> Bool { [version, namedCardVersion].contains(parserVersion) }

    private let isProven: Bool

    public init(isProven: Bool = Self.isProven) { self.isProven = isProven }

    public func read(_ notice: PaymentNotice, id: String = UUID().uuidString) -> AlertReading {
        let text = AlertText(notice.text)
        if text.flat.isEmpty { return .ignored(.unrelated) }
        // Settled from the words, before any amount is read.
        if BankMessageReader.isCode(text.flat) { return .ignored(.oneTimePassword) }
        let topic = BankMessageReader.topic(of: text)
        if case .ignored(let reason) = topic { return .ignored(reason) }
        let isFailed = topic == .failed
        let isPromised = BankMessageReader.promise.isFound(in: text.flat)
        let isRefund = !isFailed && !isPromised && (topic == .moneyBack || Self.returned.isFound(in: text.flat))

        var amounts: [Paid] = [], shops: [String] = [], cards: [String] = [], isUnclear = isPromised
        for piece in Self.pieces(of: text.lined) {
            if let paid = Self.paid(piece) {
                amounts.append(paid)
                if let card = paid.card { cards.append(card) }
            } else if Self.isCard(piece) {
                cards.append(piece)
            } else if Self.money.isFound(in: BankMessageReader.balance.replacing(in: piece, with: " ")) {
                isUnclear = true
            } else if !Self.isFiller(piece) {
                shops.append(piece)
            }
        }
        // "Axis Bank Rewards Credit Card" is a name, and no advert.
        let isOffer = Self.offer.isFound(in: Self.pieces(of: text.lined).filter { !Self.isCardName($0) }.joined(separator: " "))
        guard !isUnclear, !isOffer, Set(amounts.map(\.amount)).count == 1, let paid = amounts.first,
              let amount = BankEmailReader.amount(paid.amount), amount.minorUnits > 0
        else {
            if isFailed { return .ignored(.decline) }
            // Something was paid, but not clearly how much.
            // An amount by itself is no advert, whatever the shop is called.
            let isPayment = BankMessageReader.paid.isFound(in: text.flat) || !amounts.isEmpty
                || !isOffer && (isUnclear || Self.event.isFound(in: text.flat))
            return .ignored(isPayment ? .unreadable : .notAPayment)
        }

        let named = Self.distinct(amounts.compactMap(\.shop))
        // Several names could be the shop, its city or the card's own name.
        // They are all kept, and the user or the bank's alert settles it.
        let shop = (named.isEmpty ? Self.distinct(shops) : named).prefix(2).joined(separator: " · ")
        let isMoneyBack = isRefund || !isFailed && paid.isCredit
        let hint = Self.hint(cards)
        return .payment(ObservationCandidate(
            source: .notification,
            transport: .shortcut,
            sourceScope: LedgerStore.walletNoticeScope,
            sourceItemID: id,
            accountID: nil,
            accountHint: hint,
            kind: isMoneyBack ? .refund : .purchase,
            paymentMethod: .applePay,
            amount: isMoneyBack ? amount : Money(minorUnits: -amount.minorUnits, currencyCode: amount.currencyCode),
            merchantText: MerchantText.clean(shop),
            // Like a tap, it can't say that the bank let the payment through.
            status: isFailed ? .failed : .provisional,
            eventAt: notice.receivedAt,
            isEventTimeExact: false,
            receivedAt: notice.receivedAt,
            parserVersion: hint.digits.isEmpty ? Self.version : Self.namedCardVersion,
            needsCheck: !isProven || amount.currencyCode != "INR"
        ))
    }

    // MARK: - Taking it apart

    private struct Paid {
        var amount: String
        var shop: String?
        var card: String?
        var isCredit = false
    }

    private static func pieces(of text: String) -> [String] {
        text.split(separator: "\n").flatMap { line in
            separator.replacing(in: String(line), with: "\n").split(separator: "\n")
        }
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    }

    /// A whole piece that says how much, and perhaps where and with which card.
    private static func paid(_ piece: String) -> Paid? {
        for pattern in sentences {
            guard let match = pattern.first(in: piece), let amount = match["amount"] else { continue }
            let shop = match["shop"].map { $0.trimmingCharacters(in: .whitespaces) }
            if let shop, money.isFound(in: shop) { return nil }
            return Paid(amount: amount, shop: shop, card: match["card"], isCredit: match["sign"] == "+")
        }
        return nil
    }

    private static func isCard(_ piece: String) -> Bool {
        BankEmailReader.maskedNumber.isFound(in: piece) || !BankName.issuers(in: piece).isEmpty || network.isFound(in: piece)
    }

    private static func isCardName(_ piece: String) -> Bool { isCard(piece) && cardName.isFound(in: piece) && !pitch.isFound(in: piece) }

    private static func isFiller(_ piece: String) -> Bool { filler.isFound(in: piece) || moment.isFound(in: piece) }

    /// The bank and digits Wallet shows. The digits may be the ones Apple Pay
    /// gave this iPhone, so an unknown number is always asked about.
    private static func hint(_ cards: [String]) -> AccountHint {
        let text = cards.joined(separator: " ")
        let issuers = BankName.issuers(in: text)
        let numbers = Set(cards.compactMap { card in
            BankEmailReader.maskedNumber.first(in: card)?.range.map { BankEmailReader.lastDigits(of: String(card[$0])) }
        })
        return AccountHint(
            issuer: issuers.count == 1 ? issuers[0] : .other,
            instrument: debit.isFound(in: text) ? .debitCard : .card,
            digits: numbers.count == 1 ? numbers.first ?? "" : ""
        )
    }

    private static func distinct(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        return names.filter { !$0.isEmpty && seen.insert(MerchantIdentity(name: $0).key).inserted }
    }

    private static let money = Pattern(BankAlertFormat.money)
    private static let separator = Pattern("\\s+[·•|–—-]\\s+")
    private static let sentences: [Pattern] = {
        let amount = "(?<amount>\(BankAlertFormat.money))"
        let done = "(?:(?:was|has been|is)\\s+)?(?:(?:spent|paid|charged|debited|used|refunded|returned)\\s+)?"
        let card = "(?:\\s+(?:with|using|on)\\s+(?<card>.{2,60}?))?"
        let shop = "(?<shop>[^,].{0,79}?)"
        return [
            Pattern("^(?<sign>[+-]?)\\s?\(amount)\\.?$"),
            Pattern("^\(amount)\\s+(?:(?:purchase|payment|transaction|refund)\\s+)?\(done)(?:at|to|from|by|for)\\s+\(shop)\(card)\\.?$"),
            Pattern("^(?:you\\s+)?(?:paid|spent)\\s+\(amount)\\s+(?:at|to|for|on)\\s+\(shop)\(card)\\.?$"),
            Pattern("^(?:a\\s+)?(?:purchase|payment|transaction|refund)\\s+(?:of|for)\\s+\(amount)\\s+(?:at|to|from|for)\\s+\(shop)\(card)\\.?$"),
            Pattern("^(?<shop>[^,:]{2,80}?)\\s*[,:]\\s*\(amount)\\.?$"),
        ]
    }()
    private static let filler = Pattern(
        "^(?:(?:new|your|card|online|in[- ]app|apple pay|contactless|recent)\\s+)*(?:wallet|apple pay|transactions?|purchases?|payments?|refund(?:ed)?|approved|completed|successful"
            + "|pending|processing|declined|failed|now|just now|contactless|online|in[- ]app|today)(?:\\s+(?:approved|completed|successful|pending|declined|failed))?[.!]?$"
    )
    private static let moment = Pattern("^(?:\\d{1,2}[:.]\\d{2}(?:\\s?[ap]m)?|(?:today|yesterday)?,?\\s*(?:at\\s+)?\\d{1,2}[:.]\\d{2}(?:\\s?[ap]m)?|\\d{1,2}[-/ ][\\w]{2,9}(?:[-/ ,]+\\d{2,4})?)$")
    private static let network = Pattern("\\b(?:visa|mastercard|rupay|credit card|debit card)\\b")
    private static let cardName = Pattern("(?:\\bcard|\\d{2,4})\\)?$")
    private static let pitch = Pattern("\\d ?%|\\b(?:get|earn|win|save|off|flat|up ?to|on|with|using|your)\\b")
    private static let debit = Pattern("\\bdebit\\b")
    private static let returned = Pattern("\\brefund(?:ed)?\\b|\\breturned\\b|\\breversed\\b")
    private static let event = Pattern("\\b(?:transaction|purchase|paid|spent|charged|refund(?:ed)?)\\b")
    private static let offer = Pattern(
        "\\bcash ?back\\b|\\brewards?\\b|\\bup ?to\\b|\\d ?%|\\bvouchers?\\b|\\bcoupons?\\b|\\bdiscount|\\bt&c|\\boffers?\\b|\\bemis?\\b|\\bget .{0,30}\\boff\\b|\\bspend\\b|\\bon (?:orders|purchases) (?:above|over)\\b"
    )
}

extension PaymentObservation.Source {
    /// Whether Wallet reported this, by a tap or by a notification.
    static func isWallet(_ source: Self, _ parserVersion: String) -> Bool {
        source == .wallet || source == .notification && WalletNoticeReader.reads(parserVersion)
    }
}

extension ObservationCandidate {
    var isFromWallet: Bool { PaymentObservation.Source.isWallet(source, parserVersion) }
}

extension PaymentObservation {
    var isFromWallet: Bool { Source.isWallet(source, parserVersion) }
}

extension PaymentDraft {
    /// A payment with Apple Pay, whichever way it was noticed.
    public var isFromWallet: Bool { PaymentObservation.Source.isWallet(source, parserVersion) }
}
