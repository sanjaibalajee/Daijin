import DaijinCore
import SwiftUI

/// Everything about the Gmail connection: consent, a look before importing,
/// how it stands, and leaving.
struct GmailView: View {
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isDisconnecting = false

    private var gmail: GmailModel { model.gmail }

    var body: some View {
        Group {
            if let preview = gmail.preview, gmail.activity == nil || gmail.activity == .saving {
                GmailPreviewList(preview: preview)
            } else if let summary = gmail.summary {
                connected(summary)
            } else {
                consent
            }
        }
        .navigationTitle("Gmail")
        .navigationBarTitleDisplayMode(.inline)
        .task { await gmail.load() }
        .sensoryFeedback(Haptic.saved, trigger: gmail.imports)
    }

    // MARK: - Before connecting

    private var consent: some View {
        Page(rowsSetHeight: true) {
            Gap()
            promise("envelope", "Opens only Axis and HSBC alerts, sent or forwarded to you")
            promise("iphone", "Reads them on this iPhone, nowhere else")
            promise("indianrupeesign", "Keeps payments, card limits and bills, not the email")
            promise("lock", "Never sends, changes or deletes mail")
            promise("arrow.clockwise", "Looks again by itself when you open Daijin")
            promise("externaldrive", "Your iPhone’s own backup leaves payments out from then on. Make one in Daijin instead")
            Gap()
            Text(gmail.wasReadingRefused
                ? "Daijin wasn’t allowed to read mail. Try again and tick the box on Google’s page."
                : "Google’s permission covers all your mail. Daijin only searches for bank alerts.")
                .font(TextRole.sub.font)
                .foregroundStyle(gmail.wasReadingRefused ? Color.primary : Color.secondaryInk)
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("gmail-permission")
        }
        .bottomAction {
            if gmail.activity == nil {
                WideButton(gmail.wasReadingRefused ? "Try again" : "Connect Gmail") { gmail.connect() }
                    .accessibilityIdentifier("connect-gmail")
            } else {
                GmailProgress()
            }
        }
    }

    private func promise(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot(symbol)
            Text(text)
        }
        .padding(.vertical, Space.row)
        .frame(minHeight: Row.height)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Connected

    private func connected(_ summary: SourceSummary) -> some View {
        Page(rowsSetHeight: true) {
            VStack(alignment: .leading, spacing: Space.small) {
                Text(title).fontWeight(.semibold).accessibilityIdentifier("gmail-status")
                if let remedy {
                    Text(remedy).type(.sub)
                }
            }
            .padding(.vertical, Space.medium)
            .accessibilityElement(children: .contain)

            row("Account", summary.connection.label)
            row("Last check", summary.connection.lastSuccessAt?.stamp ?? "Never")
            if summary.connection.hasImported, let start = summary.connection.coveredFrom {
                row("Read since", start.bankDay)
            }
            if summary.payments > 0 { row("Payments found", summary.payments.formatted()) }
            if summary.unreadable > 0 { row("Couldn’t read", summary.unreadable.formatted()) }
            ForEach(summary.bindings, id: \.hint) { AccountHintRow(hint: $0.hint, hasImported: true) }
            Gap()
            if summary.connection.hasImported, summary.connection.coveredFrom != nil, summary.connection.checkpoint == nil {
                Button("Read 90 days further back") { gmail.readEarlier() }
                    .disabled(gmail.activity != nil)
                    .frame(minHeight: Row.height)
                    .accessibilityIdentifier("read-earlier")
            }
            Button("Disconnect", role: .destructive) { isDisconnecting = true }
                .foregroundStyle(.red)
                .disabled(gmail.activity == .disconnecting || gmail.activity == .connecting)
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("disconnect-gmail")
                .confirmationDialog("Disconnect Gmail?", isPresented: $isDisconnecting, titleVisibility: .visible) {
                    Button("Keep purchases") { gmail.disconnect(removingEvidence: false) }
                    Button("Remove what Gmail added", role: .destructive) { gmail.disconnect(removingEvidence: true) }
                } message: {
                    Text("Purchases that you or another source also recorded stay either way. Your mail and any forwarding rules aren’t changed.")
                }
        }
        .refreshable { if summary.connection.hasImported { await gmail.refreshAndWait() } }
        .bottomAction {
            if gmail.activity == nil { actions(summary) } else { GmailProgress() }
        }
    }

    private func row(_ name: String, _ figure: String) -> some View {
        FigureRow(name: name, figure: figure).accessibilityElement(children: .combine)
    }

    private var title: String {
        switch gmail.status {
        case .notConnected: "Not connected"
        case .readyToPreview: "Connected"
        case .waitingForFirstAlert: "No bank alerts yet"
        case .noMatches: (gmail.summary?.unreadable ?? 0) > 0 ? "Bank emails Daijin can’t read yet" : "Bank emails, but no payments"
        case .needsReview(let count, _): count == 1 ? "1 payment to check" : "\(count) payments to check"
        case .ready: "Up to date"
        case .interrupted: "Import not finished"
        case .offline: "Couldn’t reach Gmail"
        case .accessExpired: "Google access ended"
        case .accessMissing: "Daijin can’t read your mail"
        case .needsAttention(let reason): reason
        }
    }

    /// Only for states the user has to do something about outside the button.
    private var remedy: String? {
        switch gmail.status {
        case .waitingForFirstAlert: "Turn on email alerts with Axis or HSBC, or forward them to this address."
        case .offline: "Check your connection. Nothing was lost."
        case .accessMissing: "Tick the box on Google’s page to allow it."
        default: nil
        }
    }

    /// Each state leads with the one step that moves it on.
    private func actions(_ summary: SourceSummary) -> some View {
        VStack(spacing: Space.small) {
            switch gmail.status {
            case .notConnected, .accessExpired:
                WideButton("Connect again") { gmail.connect() }
            case .accessMissing:
                WideButton("Allow access") { gmail.connect() }
            case .readyToPreview:
                WideButton("See this month and last") { gmail.look() }
            case .waitingForFirstAlert, .ready:
                WideButton("Check now") { gmail.refresh() }
            case .noMatches:
                WideButton("Look back 90 days") { gmail.look(days: 90) }
                QuietButton("Check now") { gmail.refresh() }
            case .needsReview:
                WideButton("Open Review", action: openReview)
                QuietButton("Check now") { gmail.refresh() }
            case .interrupted:
                WideButton("Finish importing") { gmail.refresh() }
            case .offline, .needsAttention:
                WideButton("Try again") {
                    if summary.connection.hasImported { gmail.refresh() } else { gmail.look() }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// What is happening, and a way to stop it where that is safe.
private struct GmailProgress: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let activity = model.gmail.activity
        VStack(spacing: Space.small) {
            HStack(spacing: Space.small) {
                ProgressView()
                Text(label(activity))
                    .monospacedDigit()
                    .rollsDigits(activity)
            }
            .frame(minHeight: Row.target)
            .accessibilityElement(children: .combine)
            if activity?.canStop == true {
                QuietButton("Stop") { model.gmail.stop() }.accessibilityIdentifier("stop-gmail")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func label(_ activity: GmailModel.Activity?) -> String {
        switch activity {
        case .connecting: "Connecting"
        case .checking(0): "Checking"
        case .checking(1): "Checked 1 email"
        case .checking(let count): "Checked \(count) emails"
        case .saving: "Importing"
        case .disconnecting: "Disconnecting"
        case nil: ""
        }
    }
}

/// What an import would add. Nothing has been written yet.
private struct GmailPreviewList: View {
    var preview: GmailPreview
    @Environment(AppModel.self) private var model

    private var title: String {
        switch (preview.payments.count, preview.bills.count) {
        case (0, 1): "Import 1 bill"
        case (0, let bills): "Import \(bills) bills"
        case (1, _): "Import 1 payment"
        case (let payments, _): "Import \(payments) payments"
        }
    }

    var body: some View {
        Page(rowsSetHeight: true) {
            ForEach(preview.accounts, id: \.self) { AccountHintRow(hint: $0) }
            if preview.unreadable > 0 {
                FigureRow(name: "Couldn’t read", figure: preview.unreadable.formatted())
                    .accessibilityElement(children: .combine)
            }
            Gap()
            // Bills are only added to Review, where each is looked at once more.
            ForEach(preview.bills, id: \.sourceItemID) { bill in
                FigureRow(name: bill.hint.billTitle, figure: "\(bill.total.formatted()), due \(bill.dueAt.bankDay)", icon: "calendar")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bill-row")
            }
            ForEach(preview.payments, id: \.sourceItemID) { PaymentRow(payment: $0) }
        }
        .bottomAction {
            if model.gmail.activity == nil {
                VStack(spacing: Space.small) {
                    WideButton(title) {
                        model.gmail.importPreview()
                    }
                    .accessibilityIdentifier("import-gmail")
                    QuietButton("Not now") { model.gmail.dismissPreview() }
                }
            } else {
                GmailProgress()
            }
        }
    }
}

/// A card as the bank names it, and the account its payments go to.
private struct AccountHintRow: View {
    var hint: AccountHint
    /// Earlier payments are already filed, and a new choice leaves them alone.
    var hasImported = false
    @Environment(AppModel.self) private var model
    @State private var adding: Account?
    @State private var added: Account.ID?
    @State private var changing: Account.ID?

    var body: some View {
        let chosen = model.gmail.accounts[hint]
        Menu {
            Picker("Account", selection: Binding(get: { chosen }, set: { choose($0) })) {
                ForEach(model.spendingAccounts.filter { $0.kind != .cash }) { Text($0.fullName).tag(Account.ID?.some($0.id)) }
            }
            .pickerStyle(.inline)
            Button("New account", systemImage: "plus") { adding = .named(by: hint) }
        } label: {
            FigureRow(name: hint.title, figure: name(of: chosen), symbol: "chevron.up.chevron.down")
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("account-hint")
        .sheet(item: $adding, onDismiss: { choose(added); added = nil }) { account in
            AccountEditor(account: account, isNew: true) { added = $0 }
        }
        .confirmationDialog(
            "Use \(name(of: changing)) from now on?",
            isPresented: Binding(get: { changing != nil }, set: { if !$0 { changing = nil } }),
            titleVisibility: .visible,
            presenting: changing
        ) { id in
            Button("Use for new payments") { model.gmail.file(hint, under: id) }
        } message: { _ in
            Text("Payments already imported stay in \(name(of: chosen)).")
        }
    }

    private func choose(_ id: Account.ID?) {
        guard let id, id != model.gmail.accounts[hint] else { return }
        if hasImported { changing = id } else { model.gmail.file(hint, under: id) }
    }

    private func name(of id: Account.ID?) -> String {
        model.accounts.first { $0.id == id }?.name ?? "Choose account"
    }
}

extension Account {
    /// A starting point for the card or account a bank wrote about.
    static func named(by hint: AccountHint) -> Account {
        let isCard = hint.instrument == .card
        let bank = hint.issuer == .other ? "" : hint.issuer.shortName
        return Account(
            name: "\(bank) \(isCard ? "Credit Card" : "Bank")".trimmingCharacters(in: .whitespaces),
            kind: isCard ? .creditCard : .bank,
            issuer: hint.issuer,
            // A debit card's digits aren't its account's.
            lastFour: hint.instrument != .debitCard && isValidLastFour(hint.digits) ? hint.digits : nil,
            createdAt: .now
        )
    }
}
