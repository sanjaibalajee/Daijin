import Foundation
import Synchronization
import Testing
@testable import DaijinCore

@Suite("Importing from Gmail (scripted mailbox, no network)")
struct GmailImportTests {
    private let mailbox = GmailAccount(id: "google-1", email: "alerts@example.com")

    /// An Axis card alert with its own shop and time. Synthetic.
    private func alert(_ index: Int, paise: Int = 425_00, at date: Date) -> GmailMessage {
        let printed = date.formatted(.verbatim(
            "\(day: .twoDigits)-\(month: .twoDigits)-\(year: .defaultDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):00",
            timeZone: Fixture.calendar.timeZone, calendar: Fixture.calendar
        ))
        return GmailMessage(
            scripted: "m\(index)", from: SyntheticMail.axisSender, authentication: SyntheticMail.axisPass,
            plain: "Thank you for using your Card no. XX4321 for INR \(paise / 100).00 at SHOP \(["ALPHA", "BETA", "GAMMA", "DELTA"][index % 4]) on \(printed) IST.",
            receivedAt: date + 40
        )
    }

    private func setUp(_ gmail: ScriptedGmail, proven: Set<String> = ["axis.card.usage"]) async throws -> (LedgerStore, GmailImporter) {
        let store = try await LedgerStore.fixture()
        var card = Fixture.card
        card.lastFour = "4321"
        try await store.saveAccount(card)
        try await store.connectSource(.email, scope: mailbox.id, label: mailbox.email, now: Fixture.now)
        return (store, importer(store, gmail, proven: proven))
    }

    private func importer(_ store: LedgerStore, _ gmail: ScriptedGmail, proven: Set<String> = ["axis.card.usage"], now: Date = Fixture.now) -> GmailImporter {
        GmailImporter(
            store: store, client: gmail, accountID: mailbox.id, reader: BankEmailReader(provenFormats: proven),
            now: { now }, pause: { _ in }
        )
    }

    private func bodies(_ gmail: ScriptedGmail) async -> [String] {
        await gmail.calls.compactMap { if case .body(let id) = $0 { id } else { nil } }
    }

    // MARK: - The pilot

    @Test("A forwarded alert becomes one editable purchase, and a second sync adds nothing")
    func forwardedAlert() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [GmailMessage(
            scripted: "f1", from: "Me <me@icloud.com>", subject: "Fwd: Transaction alert",
            plain: BankEmailTests.appleForward(SyntheticMail.axisUsage, SyntheticMail.axisSender), receivedAt: Fixture.date(15, 14)
        )])
        let (store, importer) = try await setUp(gmail)
        try await importer.refresh()

        #expect(try await store.entryCount() == 1)
        let row = try #require(try await store.activity(matching: .everything, calendar: Fixture.calendar).days.first?.rows.first)
        #expect(row.entry.merchantName == "CAFE MOCHA" && row.sources == [.email])
        #expect(try await store.sourceSummary(.email)?.status == .needsReview(count: 1, lastSuccess: Fixture.now))

        _ = try await store.acceptAlerts([row.id])
        _ = try await store.update(row.id, with: EntryDraft(
            amount: .inr(paise: 400_00), merchantName: "Cafe Mocha", categoryID: SpendingCategory.cafes,
            accountID: Fixture.card.id, paymentMethod: .card, occurredAt: row.entry.occurredAt
        ))
        let edited = try await store.export().contents
        await gmail.forgetCalls()
        #expect(try await importer.refresh().isEmpty)
        #expect(await bodies(gmail).isEmpty)
        #expect(try await store.export().contents == edited)
        #expect(try await store.spending().confirmed == .inr(paise: 400_00))
        #expect(try await store.sourceSummary(.email)?.status == .ready(lastSuccess: Fixture.now))
    }

    @Test("One alert forwarded twice counts once, and a second purchase like it still counts", arguments: [true, false])
    func forwardedTwice(hasAccount: Bool) async throws {
        func forward(_ id: String, sent: String, hour: Int) -> GmailMessage {
            GmailMessage(
                scripted: id, from: "Me <me@icloud.com>", subject: "Fwd: Alert",
                plain: BankEmailTests.appleForward(SyntheticMail.hsbcTransaction, SyntheticMail.hsbcSender).replacing("1:06:00 PM", with: sent),
                receivedAt: Fixture.date(15, hour)
            )
        }
        let gmail = ScriptedGmail(account: mailbox, messages: [
            forward("f1", sent: "1:06:22 PM", hour: 20), forward("f2", sent: "1:06:22 PM", hour: 21), forward("f3", sent: "6:40:05 PM", hour: 22),
        ])
        let (store, importer) = try await setUp(gmail)
        var card = Account(name: "HSBC", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.now)
        if !hasAccount { card.lastFour = nil }
        try await store.saveAccount(card)
        try await importer.refresh()
        if !hasAccount {
            #expect(try await store.heldObservations().count == 3)
            try await store.bind(AccountHint(issuer: .hsbc, instrument: .card, digits: "9876"), in: mailbox.id, of: .email, to: card.id)
        }
        #expect(try await store.entryCount() == 2)
        let evidence = try await store.export().observations
        #expect(evidence.count == 3)
        #expect(Set(evidence.filter { ["f1", "f2"].contains($0.sourceItemID) }.map(\.entryID)).count == 1)
        #expect(try await importer.refresh().isEmpty)
        #expect(try await store.entryCount() == 2)
    }

    @Test("A tap and the alert forwarded a day later are one purchase, whichever comes first", arguments: [true, false])
    func tapAndLateForward(tapFirst: Bool) async throws {
        let store = try await MessageLedgerTests.store(.email)
        let card = Account(name: "HSBC", kind: .creditCard, issuer: .hsbc, lastFour: "9876", createdAt: Fixture.now)
        try await store.saveAccount(card)
        try await store.connectWallet(to: card.id, now: Fixture.date(1))
        let tap = WalletTap(amountText: "₹612.40", merchantText: "Book Club", cardLabel: nil, time: nil, receivedAt: Fixture.date(15, 13, 5), accountID: card.id)
        let mail = BankEmail(
            mailbox: "google-1", messageID: "f1", sender: "Me <me@icloud.com>", subject: "Fwd: Alert", authentication: nil,
            plainText: BankEmailTests.appleForward(SyntheticMail.hsbcTransaction, SyntheticMail.hsbcSender), html: nil, receivedAt: Fixture.date(16, 17)
        )
        guard case .payment(let candidate) = BankEmailReader().read(mail) else { Issue.record(); return }
        if tapFirst { try await store.record(tap, now: Fixture.now) }
        try await store.ingest(candidate, now: Fixture.now)
        if !tapFirst { try await store.record(tap, now: Fixture.now) }
        #expect(try await store.entryCount() == 1)
    }

    @Test("An OTP in the same mailbox as a purchase never becomes one")
    func mixedMail() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [
            alert(0, at: Fixture.date(15, 13)),
            GmailMessage(scripted: "otp", from: SyntheticMail.axisSender, plain: "482913 is your OTP for INR 425.00 at SHOP ALPHA.", receivedAt: Fixture.date(15, 13)),
            GmailMessage(scripted: "news", from: "news@example.com", plain: "INR 1.00 was debited", receivedAt: Fixture.date(15, 13)),
        ])
        let (store, importer) = try await setUp(gmail)
        #expect(try await importer.refresh().count == 1)
        #expect(try await store.spending().confirmed == .inr(paise: 425_00))
        #expect(try await store.sourceSummary(.email)?.bankItems == 2)
    }

    @Test("A purchase made just now is told of once, for its photo; an older one and one already here are not")
    func justPaid() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [alert(0, at: Fixture.date(16, 17, 50)), alert(1, at: Fixture.date(16, 17, 10))])
        let (store, importer) = try await setUp(gmail)
        let reports = Log<CaptureReport>()
        try await importer.refresh(justPaid: { reports.add($0) })
        #expect(try await store.entryCount() == 2)
        #expect(reports.items.map(\.sourceItemID) == ["m0"])
        #expect(reports.items.first?.paidAt == Fixture.date(16, 17, 50) && reports.items.first?.merchantKey == MerchantIdentity(name: "SHOP ALPHA").key)
        try await importer.refresh(justPaid: { reports.add($0) })
        #expect(reports.items.count == 1)
    }

    /// Where a payment ends up when its alert is read.
    enum Landing: CaseIterable { case counted, toCheck, unknownCard }

    @Test("A purchase a tap told of before is not told of again by its alert", arguments: Landing.allCases, [true, false])
    func justPaidOnce(landing: Landing, tapFirst: Bool) async throws {
        let store = try await LedgerStore.fixture()
        var card = Fixture.card
        card.lastFour = landing == .unknownCard ? "9876" : "4321"
        try await store.saveAccount(card)
        try await store.connectSource(.email, scope: mailbox.id, label: mailbox.email, now: Fixture.now)
        if tapFirst {
            try await store.connectWallet(to: card.id, now: Fixture.date(1))
            try await store.record(WalletTap(
                amountText: "₹425.00", merchantText: "Shop Alpha", cardLabel: nil, time: nil, receivedAt: Fixture.date(16, 17, 50), accountID: card.id
            ), now: Fixture.now)
        }
        let gmail = ScriptedGmail(account: mailbox, messages: [alert(0, at: Fixture.date(16, 17, 50))])
        let reports = Log<CaptureReport>()
        try await importer(store, gmail, proven: landing == .toCheck ? [] : ["axis.card.usage"]).refresh(justPaid: { reports.add($0) })
        #expect(reports.items.map(\.sourceItemID) == (tapFirst ? [] : ["m0"]))
        #expect(try await store.heldObservations().count == (landing == .unknownCard ? 1 : 0))
        #expect(try await store.entryCount() == (landing == .unknownCard && !tapFirst ? 0 : 1))
    }

    // MARK: - Paging and resuming

    /// 401 alerts, 90 minutes apart, over 25 days.
    private func backlog() -> [GmailMessage] {
        (0..<401).map { alert($0, paise: ($0 + 1) * 100, at: Fixture.now - Double($0 + 1) * 5_400) }
    }
    private let backlogTotal = Money.inr(paise: Int64((1...401).reduce(0, +)) * 100)

    @Test("Every page is fetched, each body once")
    func paging() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: backlog())
        let (store, importer) = try await setUp(gmail)
        #expect(try await importer.refresh().count == 401)
        let fetched = await bodies(gmail)
        #expect(fetched.count == 401 && Set(fetched).count == 401)
        #expect(await gmail.calls.count { if case .list = $0 { true } else { false } } == 17)
        #expect(try await store.spending().confirmed == backlogTotal)
    }

    struct Interruption: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var error: any Error
        var status: SourceStatus
    }

    @Test("A 401-message import interrupted anywhere resumes without gaps or duplicates", arguments: [
        Interruption(testDescription: "rate limit", error: GmailError.busy(retryAfter: nil), status: .needsAttention(reason: "Gmail is busy")),
        Interruption(testDescription: "revoked consent", error: GmailError.accessExpired, status: .accessExpired(lastSuccess: nil)),
        Interruption(testDescription: "lost connection", error: GmailError.offline, status: .offline(lastSuccess: nil)),
        Interruption(testDescription: "app closed", error: CancellationError(), status: .interrupted(lastSuccess: nil)),
    ], [30, 137, 290])
    func interrupted(by interruption: Interruption, atCall limit: Int) async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: backlog())
        let (store, first) = try await setUp(gmail)
        let error = interruption.error
        await gmail.fail { _, index in index >= limit ? error : nil }
        await #expect(throws: (any Error).self) { try await first.refresh() }
        let partial = try await store.entryCount()
        #expect(partial > 0 && partial < 401 && partial % 25 == 0)
        #expect(try await store.sourceSummary(.email)?.status == interruption.status)

        // Later, new mail has arrived and shifted every page.
        await gmail.fail(nil)
        await gmail.forgetCalls()
        await gmail.deliver(alert(900, paise: 9_00, at: Fixture.now + 3_000))
        let later = importer(store, gmail, now: Fixture.now + 7_200)
        try await later.refresh()
        // The unfinished stretch and the time since are both covered.
        #expect(try await store.entryCount() == 402)
        #expect(await bodies(gmail).count == 402 - partial)
        #expect(try await store.spending().confirmed.minorUnits == backlogTotal.minorUnits + 9_00)
        #expect(try await store.sourceSummary(.email)?.connection.lastSuccessAt == Fixture.now + 7_200)
        try await later.refresh()
        #expect(try await store.entryCount() == 402)
    }

    @Test("A short rate limit is waited out")
    func backoff() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [alert(0, at: Fixture.date(15))])
        let (store, _) = try await setUp(gmail)
        await gmail.fail { _, index in index < 3 ? GmailError.busy(retryAfter: index == 0 ? 7 : nil) : nil }
        let waits = Log<TimeInterval>()
        let importer = GmailImporter(
            store: store, client: gmail, accountID: mailbox.id, now: { Fixture.now }, pause: { waits.add($0) }
        )
        try await importer.refresh()
        #expect(waits.items == [7, 2, 4])
        #expect(try await store.entryCount() == 1)
    }

    @Test("A page and its checkpoint are saved together or not at all")
    func atomicPages() async throws {
        let gmail = ScriptedGmail(account: mailbox)
        let (store, _) = try await setUp(gmail)
        let session = try #require(try await store.sourceConnection(.email)).session
        var foreign = MatchingTests.candidate("b")
        foreign.sourceScope = "someone-else"
        var good = MatchingTests.candidate("a")
        good.sourceScope = mailbox.id
        let page = ObservationPage(candidates: [good, foreign], nextCheckpoint: "next")
        await #expect(throws: LedgerError.sourceSessionEnded) { try await store.commit(page, session: session) }
        #expect(try await store.entryCount() == 0)
        #expect(try await store.sourceConnection(.email)?.checkpoint == nil)
        #expect(try await store.knownItems(among: ["a"], session: session, parserVersion: "x").isEmpty)
    }

    @Test("Stopping refuses work already under way", arguments: ["stop", "disconnect", "erase", "newer run"])
    func stopped(how: String) async throws {
        let gmail = ScriptedGmail(account: mailbox)
        let (store, _) = try await setUp(gmail)
        let session = try #require(try await store.sourceConnection(.email)).session
        switch how {
        case "stop": try await store.endSourceSession(.email)
        case "disconnect": try await store.disconnectSource(.email, removingEvidence: false)
        case "erase": try await store.eraseAllRecords()
        default: _ = try await store.beginSourceSession(.email, scope: mailbox.id)
        }
        var item = MatchingTests.candidate("a")
        item.sourceScope = mailbox.id
        let page = ObservationPage(candidates: [item], nextCheckpoint: nil)
        await #expect(throws: LedgerError.sourceSessionEnded) { try await store.commit(page, session: session) }
        await #expect(throws: LedgerError.sourceSessionEnded) { try await store.recordProblem(.offline, session: session) }
        #expect(try await store.entryCount() == 0)
    }

    @Test("A mailbox change can't write into the first one's ledger")
    func accountChange() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [alert(0, at: Fixture.date(15))])
        let (store, _) = try await setUp(gmail)
        await #expect(throws: LedgerError.anotherSourceConnected) {
            try await store.connectSource(.email, scope: "google-2", label: "other@example.com")
        }
        let wrong = GmailImporter(store: store, client: gmail, accountID: "google-2", now: { Fixture.now }, pause: { _ in })
        await #expect(throws: LedgerError.sourceSessionEnded) { try await wrong.refresh() }
        #expect(await gmail.calls.isEmpty)
    }

    @Test("A message deleted meanwhile is skipped, and an unreadable one is tried again after an update")
    func oddMessages() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [
            alert(0, at: Fixture.date(15)), alert(1, at: Fixture.date(14)),
            GmailMessage(scripted: "odd", from: SyntheticMail.axisSender, plain: "INR 5.00 was debited, oddly.", receivedAt: Fixture.date(1)),
        ])
        await gmail.fail { call, _ in call == .body("m1") ? GmailError.notFound : nil }
        let (store, importer) = try await setUp(gmail)
        #expect(try await importer.refresh().count == 1)
        #expect(try await store.sourceSummary(.email)?.unreadable == 1)

        await gmail.forgetCalls()
        try await importer.refresh()
        #expect(await bodies(gmail).isEmpty)
        // As if the note had been left by an earlier version.
        try await store.writer.write { try $0.execute(sql: "UPDATE sourceItem SET parserVersion = 'email-0'") }
        try await importer.refresh()
        #expect(await bodies(gmail) == ["odd"])
        #expect(try await store.entryCount() == 1)
    }

    // MARK: - Preview

    @Test("A preview writes nothing, and importing adds exactly what it showed")
    func preview() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: (0..<60).map { alert($0, at: Fixture.now - Double($0 + 1) * 40_000) })
        let (store, importer) = try await setUp(gmail)
        let before = try await store.export().contents
        let preview = try await importer.preview()
        #expect(try await store.export().contents == before)
        #expect(try await store.sourceSummary(.email)?.status == .readyToPreview)
        #expect(preview.payments.count == 60 && preview.accounts.map(\.digits) == ["4321"])

        await gmail.forgetCalls()
        #expect(try await importer.save(preview).count == 60)
        #expect(await gmail.calls.isEmpty)
        #expect(try await store.entryCount() == 60)
        #expect(try await importer.refresh().isEmpty)
        // A wider look skips what is already here.
        #expect(try await importer.preview(days: 90).payments.isEmpty)
    }

    @Test("The preview covers this month and the whole one before it")
    func previewWindow() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [
            alert(0, at: Fixture.date(1, 0, 5, month: 11)), alert(1, at: Fixture.date(31, 23, month: 10)), alert(2, at: Fixture.now - 60),
        ])
        let (_, importer) = try await setUp(gmail)
        #expect(try await importer.preview().payments.map(\.sourceItemID) == ["m2", "m0"])
        #expect(try await importer.preview(days: 90).payments.count == 3)
    }

    @Test("An import of a preview cut short finishes from Gmail")
    func interruptedPreviewImport() async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: backlog())
        let (store, importer) = try await setUp(gmail)
        var preview = try await importer.preview()
        preview.pages.removeLast(10) // The app closes after the seventh page.
        try await importer.save(preview)
        #expect(try await store.sourceSummary(.email)?.status == .interrupted(lastSuccess: nil))
        try await importer.refresh()
        #expect(try await store.entryCount() == 401)
        #expect(try await store.spending().confirmed == backlogTotal)
    }

    // MARK: - Status

    @Test("Waiting, nothing found, and expired access are different states")
    func statuses() async throws {
        let gmail = ScriptedGmail(account: mailbox)
        let (store, importer) = try await setUp(gmail)
        func status() async throws -> SourceStatus? { try await store.sourceSummary(.email)?.status }
        #expect(try await status() == .readyToPreview)
        try await importer.refresh()
        #expect(try await status() == .waitingForFirstAlert(lastSuccess: Fixture.now))

        await gmail.deliver(GmailMessage(scripted: "ad", from: SyntheticMail.axisSender, plain: "Win a car!", receivedAt: Fixture.date(15)))
        try await importer.refresh()
        #expect(try await status() == .noMatches(lastSuccess: Fixture.now))

        try await gmail.revoke()
        await #expect(throws: GmailError.accessExpired) { try await importer.refresh() }
        #expect(try await status() == .accessExpired(lastSuccess: Fixture.now))
        // Reconnecting the same mailbox keeps its progress and clears the problem.
        try await store.connectSource(.email, scope: mailbox.id, label: mailbox.email)
        #expect(try await status() == .noMatches(lastSuccess: Fixture.now))
        try await store.disconnectSource(.email, removingEvidence: true)
        #expect(try await store.sourceSummary(.email) == nil)
    }

    // MARK: - Disconnect

    @Test("Disconnecting keeps the ledger, or removes only what nothing else vouches for", arguments: [false, true])
    func disconnecting(removing: Bool) async throws {
        let gmail = ScriptedGmail(account: mailbox, messages: [alert(0, at: Fixture.date(15, 13)), alert(1, at: Fixture.date(14, 13))])
        let (store, importer) = try await setUp(gmail)
        // A tap for the first purchase, and something unrelated added by hand.
        try await store.ingest(MatchingTests.candidate("tap", source: .wallet, merchant: "SHOP ALPHA", status: .provisional, at: Fixture.date(15, 13)))
        try await store.add(paise: 50_00, merchant: "Tea")
        try await importer.refresh()
        #expect(try await store.entryCount() == 3)
        #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 900_00), awaiting: .zero))

        try await store.disconnectSource(.email, removingEvidence: removing)
        if removing {
            // The tap stays, but is only as certain as a tap.
            #expect(try await store.spending() == SpendingTotal(confirmed: .inr(paise: 50_00), awaiting: .inr(paise: 425_00)))
        } else {
            #expect(try await store.spending().confirmed == .inr(paise: 900_00))
        }

        // Connecting again never doubles anything.
        try await store.connectSource(.email, scope: mailbox.id, label: mailbox.email)
        try await importer.refresh()
        #expect(try await store.entryCount() == 3)
        #expect(try await store.spending().confirmed == .inr(paise: 900_00))
    }

    // MARK: - REST

    @Test("Requests are read-only, carry the account's token, and encode the search")
    func requests() async throws {
        let seen = Log<URLRequest>()
        let client = GmailRESTClient(accountID: mailbox.id, authorizer: ScriptedGmail(account: mailbox)) { request in
            seen.add(request)
            let isList = request.url!.path().hasSuffix("/messages")
            let body = isList ? #"{"messages":[{"id":"a"}],"nextPageToken":"p2"}"# : #"{"id":"a","internalDate":"1000","payload":{}}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let page = try await client.messageIDs(matching: "a+b", pageToken: "p1", limit: 25)
        #expect(page.ids == ["a"] && page.nextPageToken == "p2")
        #expect(try await client.message("a").receivedAt == Date(timeIntervalSince1970: 1))
        for request in seen.items {
            #expect(request.httpMethod == "GET" && request.url?.host() == "gmail.googleapis.com")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer scripted-token")
        }
        let list = try #require(seen.items.first?.url?.query())
        #expect(list.contains("q=a%2Bb") && list.contains("pageToken=p1"))

        let other = GmailRESTClient(accountID: "google-2", authorizer: ScriptedGmail(account: mailbox)) { _ in throw GmailError.unexpected }
        await #expect(throws: GmailError.wrongAccount) { try await other.message("a") }
    }

    @Test("A search that finds nothing is an empty page, not a failure")
    func nothingFound() async throws {
        let client = GmailRESTClient(accountID: mailbox.id, authorizer: ScriptedGmail(account: mailbox)) { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!)
        }
        let page = try await client.messageIDs(matching: "a", pageToken: nil, limit: 25)
        #expect(page.ids.isEmpty && page.nextPageToken == nil)
        // A message always has an ID, so nothing at all is still wrong.
        await #expect(throws: GmailError.unexpected) { try await client.message("a") }
    }

    @Test("Each failure maps to its own remedy", arguments: [
        (401, "", GmailError.accessExpired), (404, "", .notFound), (429, "", .busy(retryAfter: 9)), (503, "", .busy(retryAfter: 9)),
        (403, "rateLimitExceeded", .busy(retryAfter: 9)), (403, "insufficientPermissions", .accessMissing), (403, "accessNotConfigured", .apiDisabled),
        (403, "domainPolicy", .unexpected),
        (200, "", .unexpected),
    ])
    func failures(code: Int, reason: String, expected: GmailError) async {
        let client = GmailRESTClient(accountID: mailbox.id, authorizer: ScriptedGmail(account: mailbox)) { request in
            (Data(#"{"error":{"errors":[{"reason":"\#(reason)"}]}}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "9"])!)
        }
        await #expect(throws: expected) { try await client.message("a") }
        let offline = GmailRESTClient(accountID: mailbox.id, authorizer: ScriptedGmail(account: mailbox)) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: GmailError.offline) { try await offline.message("a") }
    }

    @Test("Nested parts are decoded, attachments are not, and mail never prints")
    func mime() throws {
        func encoded(_ text: String, _ encoding: String.Encoding = .utf8) -> String {
            text.data(using: encoding)!.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
        }
        let json = """
            {"id":"a","internalDate":"1765800000000","payload":{"mimeType":"multipart/mixed",
            "headers":[{"name":"from","value":"alerts@axisbank.com"},{"name":"Authentication-Results","value":"mx.google.com; ok"},{"name":"Authentication-Results","value":"forged"}],
            "parts":[{"mimeType":"multipart/alternative","parts":[
              {"mimeType":"text/plain","body":{"data":"\(encoded("₹1 – ok??>>~"))"}},
              {"mimeType":"text/html","body":{"data":"\(encoded("<b>caf\u{e9}</b>", .windowsCP1252))"}}]},
              {"mimeType":"text/plain","filename":"statement.txt","body":{"attachmentId":"x","data":"\(encoded("secret"))"}}]}}
            """
        let message = try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        let mail = try #require(message.email(mailbox: "m"))
        #expect(mail.plainText == "₹1 – ok??>>~" && mail.html == "<b>café</b>")
        #expect(mail.sender == "alerts@axisbank.com" && mail.authentication == "mx.google.com; ok")
        var dumped = "\(message) \(mail)"
        dump(message, to: &dumped)
        dump(mail, to: &dumped)
        debugPrint(message, mail, to: &dumped)
        #expect(!dumped.contains("axis") && !dumped.contains("ok"))
    }

    @Test("The ledger leaves backups while it holds anything from Gmail")
    func backups() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = try LedgerVault(directory: folder)
        /// macOS applies a change to this flag a few milliseconds later.
        func becomes(excluded: Bool) async throws -> Bool {
            try await vault.updateBackupPolicy()
            for _ in 0..<100 {
                let values = try URL(filePath: folder.path(percentEncoded: false)).resourceValues(forKeys: [.isExcludedFromBackupKey])
                if values.isExcludedFromBackup == excluded { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        #expect(try await becomes(excluded: false))
        try await vault.personal.connectSource(.email, scope: "m", label: "a@example.com")
        #expect(try await becomes(excluded: true))
        try await vault.personal.disconnectSource(.email, removingEvidence: true)
        #expect(try await becomes(excluded: false))
    }

    @Test("Only bank mail and forwarded bank mail is searched for")
    func query() {
        let query = GmailSource.window(days: 30, until: Fixture.now).query
        #expect(query.contains("from:(axisbank.com OR axis.bank.in OR hsbc.co.in OR hsbc.bank.in)"))
        #expect(query.contains("\"forwarded message\"") && query.contains("before:\(Int(Fixture.now.timeIntervalSince1970))"))
        #expect(query.contains("after:\(Int(Fixture.date(16, 0, month: 11).timeIntervalSince1970))"))
    }
}

/// What a closure was called with.
private final class Log<Item: Sendable>: Sendable {
    private let stored = Mutex<[Item]>([])
    var items: [Item] { stored.withLock { $0 } }
    func add(_ item: Item) { stored.withLock { $0.append(item) } }
}
