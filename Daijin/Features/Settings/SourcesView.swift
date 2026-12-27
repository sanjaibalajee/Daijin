import DaijinCore
import SwiftUI

/// The pages under Sources. By value, like Settings around them and the entries
/// inside them: a stack that mixes values with views goes back to the wrong page.
enum SourceRoute: Hashable {
    case gmail, applePay, statements
    case statement(StatementImport.ID)
    case messages(SourceChannel)
}

/// Sources on their own, for a ledger that has none yet.
struct SourcesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SourcesView {
                dismiss()
                model.openReview()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentsProblems()
    }
}

/// What fills the ledger. Every source is optional and stands on its own.
struct SourcesView: View {
    /// Closes Settings and shows Review.
    var openReview: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            row("Added by you", "On")
            if model.isDemo {
                row("Gmail", "In your own ledger")
            } else if model.gmail.isAvailable {
                NavigationLink(value: SourceRoute.gmail) { row("Gmail", gmailStatus) }
                    .accessibilityIdentifier("gmail")
            } else {
                row("Gmail", "Not in this build")
            }
            if model.isDemo {
                row("Apple Pay", "In your own ledger")
            } else {
                NavigationLink(value: SourceRoute.applePay) { row("Apple Pay", walletStatus) }
                    .accessibilityIdentifier("apple-pay")
            }
            if model.isDemo {
                row("Statements", "In your own ledger")
            } else {
                NavigationLink(value: SourceRoute.statements) { row("Statements", statementStatus) }
                    .accessibilityIdentifier("statements")
            }
            messages(model.walletNotices, id: "wallet-notifications")
            messages(model.sms, id: "bank-sms")
            messages(model.bankNotices, id: "bank-notifications")
            messages(model.mail, id: "mail")
            Gap()
            row("Last sync", lastSync)
            checked
        }
        .navigationDestination(for: SourceRoute.self) { route in
            switch route {
            case .gmail: GmailView(openReview: openReview)
            case .applePay: ApplePayView(openReview: openReview)
            case .statements: StatementsView(openReview: openReview)
            case .statement(let id): StatementView(id: id, openReview: openReview)
            case .messages(let channel):
                if let messages = model.messages.first(where: { $0.channel == channel }) { MessagesView(messages: messages, openReview: openReview) }
            }
        }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.gmail.load()
            await model.wallet.load()
            for messages in model.messages { await messages.load() }
            await model.statements.load()
        }
    }

    @ViewBuilder
    private func messages(_ messages: MessageModel, id: String) -> some View {
        let name = messages.channel.name
        if model.isDemo {
            row(name, "In your own ledger")
        } else if !messages.isSupported {
            row(name, "Needs iOS 27")
        } else {
            NavigationLink(value: SourceRoute.messages(messages.channel)) { row(name, status(of: messages)) }
                .accessibilityIdentifier(id)
        }
    }

    private func status(of messages: MessageModel) -> String {
        guard let summary = messages.summary else { return "Off" }
        if summary.sinceConnecting == 0 { return "Waiting" }
        return summary.toReview > 0 ? "\(summary.toReview) to check" : "On"
    }

    private var lastSync: String {
        guard !model.isDemo else { return "Never" }
        return model.gmail.summary?.connection.lastSuccessAt?.stamp ?? "Never"
    }

    /// How far each account agrees with its bank. A sync proves nothing of that.
    @ViewBuilder
    private var checked: some View {
        let accounts = model.isDemo ? [] : model.spendingAccounts.filter { $0.kind != .cash }
        if accounts.isEmpty {
            row("Checked against a statement", "Never")
        } else {
            Gap()
            Text("Checked against a statement").foregroundStyle(Color.secondaryInk)
            ForEach(accounts) { row($0.name, model.statements.checked[$0.id]?.bankDays ?? "Never") }
        }
    }

    private var statementStatus: String {
        let count = model.statements.reports.count
        return count == 0 ? "None" : "\(count) imported"
    }

    private var walletStatus: String {
        guard let summary = model.wallet.summary else { return "Off" }
        if summary.sinceConnecting == 0 { return "Waiting" }
        return summary.toReview > 0 ? "\(summary.toReview) to check" : "On"
    }

    private var gmailStatus: String {
        if model.gmail.activity?.canStop == true { return "Checking" }
        return switch model.gmail.status {
        case .notConnected: "Off"
        case .readyToPreview: "Connected"
        case .waitingForFirstAlert: "No alerts yet"
        case .noMatches: "No payments"
        case .needsReview(let count, _): "\(count) to check"
        case .ready: "On"
        case .interrupted: "Not finished"
        case .offline: "Offline"
        case .accessExpired: "Access ended"
        case .accessMissing: "No access"
        case .needsAttention: "Try again"
        }
    }

    private func row(_ name: String, _ status: String) -> some View {
        FigureRow(name: name, figure: status).accessibilityElement(children: .combine)
    }
}
