import DaijinCore
import SwiftUI

/// Everything about Apple Pay taps: the card they go to, setting up the
/// automation, how it stands, and turning it off.
struct ApplePayView: View {
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var chosen: Account.ID?
    @State private var adding: Account?
    @State private var isTurningOff = false
    @State private var showsSteps = false

    private var wallet: WalletModel { model.wallet }

    var body: some View {
        Group {
            if let summary = wallet.summary { on(summary) } else { off }
        }
        .navigationTitle("Apple Pay")
        .navigationBarTitleDisplayMode(.inline)
        .task { await wallet.load() }
        .onAppear { wallet.forgetSample() }
        .sheet(item: $adding) { account in
            AccountEditor(account: account, isNew: true) { chosen = $0 }
        }
    }

    // MARK: - Off

    private var off: some View {
        Page {
            AccountChoices(accounts: accounts, selection: $chosen)
            Button { adding = Account(name: "", kind: .creditCard, createdAt: .now) } label: { NewAccountLabel() }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("new-account")
        }
        .bottomAction {
            WideButton(chosen == nil ? "Choose a card" : "Turn on") {
                guard let chosen else { return }
                Task { await wallet.use(chosen) }
            }
            .disabled(chosen == nil || wallet.isWorking)
            .accessibilityIdentifier("turn-on-wallet")
        }
    }

    private var accounts: [Account] { model.spendingAccounts.filter { $0.kind != .cash } }

    // MARK: - On

    private func on(_ summary: SourceSummary) -> some View {
        let isWaiting = summary.sinceConnecting == 0
        return Page {
            Text(title(summary))
                .fontWeight(.semibold)
                .padding(.vertical, Space.medium)
                .accessibilityIdentifier("wallet-status")
            card(summary)
            FigureRow(name: "Last tap", figure: summary.connection.lastSuccessAt?.stamp ?? "None yet")
                .accessibilityElement(children: .combine)
            Gap()
            if isWaiting || showsSteps {
                steps
            } else {
                Button("Setup steps") { showsSteps = true }
            }
            sampleRow
            Gap()
            Button("Turn off", role: .destructive) { isTurningOff = true }
                .foregroundStyle(.red)
                .disabled(wallet.isWorking)
                .accessibilityIdentifier("turn-off-wallet")
                .confirmationDialog("Turn off Apple Pay?", isPresented: $isTurningOff, titleVisibility: .visible) {
                    Button("Keep purchases") { Task { await wallet.turnOff(removingTaps: false) } }
                    Button("Remove what taps added", role: .destructive) { Task { await wallet.turnOff(removingTaps: true) } }
                } message: {
                    Text("Purchases that you or a bank also recorded stay either way. Delete the automation in Shortcuts too.")
                }
        }
        .bottomAction {
            if wallet.waiting > 0 {
                WideButton("Add now") { Task { await model.refresh() } }
            } else if isWaiting || showsSteps {
                WideButton("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
            } else if summary.toReview > 0 {
                WideButton("Open Review", action: openReview)
            }
        }
    }

    private func title(_ summary: SourceSummary) -> String {
        if wallet.waiting > 0 { return wallet.waiting == 1 ? "1 tap saved, not added yet" : "\(wallet.waiting) taps saved, not added yet" }
        if summary.sinceConnecting == 0 { return "Waiting for first tap" }
        if summary.toReview > 0 { return summary.toReview == 1 ? "1 tap to check" : "\(summary.toReview) taps to check" }
        return summary.sinceConnecting == 1 ? "First tap saved" : "On"
    }

    private func card(_ summary: SourceSummary) -> some View {
        let current = summary.connection.accountID
        return Menu {
            Picker("Card", selection: Binding(get: { current }, set: { id in
                if let id, id != current { Task { await wallet.use(id) } }
            })) {
                ForEach(accounts) { Text($0.fullName).tag(Account.ID?.some($0.id)) }
            }
            .pickerStyle(.inline)
        } label: {
            FigureRow(
                name: "Card",
                figure: model.accounts.first { $0.id == current }?.fullName ?? "Choose",
                symbol: "chevron.up.chevron.down"
            )
        }
        .foregroundStyle(.primary)
        .accessibilityHint("Changes where new taps go")
        .accessibilityIdentifier("wallet-card")
    }

    private var steps: some View {
        Group {
            step(1, "In Shortcuts, open Automation, tap + and choose Transaction")
            step(2, "Pick only this card, then Run Immediately")
            step(3, "Add the action Record Wallet tap")
            step(4, "Fill in Amount, Merchant and Card from Shortcut Input")
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: "\(number).circle").imageScale(.large).accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var sampleRow: some View {
        Button { Task { await wallet.trySample() } } label: {
            FigureRow(name: "Try a sample tap", figure: sampleResult)
        }
        .foregroundStyle(.primary)
        .disabled(wallet.sample == .running)
        .accessibilityIdentifier("sample-tap")
    }

    private var sampleResult: String {
        switch wallet.sample {
        case .worked: "Works, nothing added"
        case .failed: "Didn’t work"
        case .running, nil: ""
        }
    }
}
