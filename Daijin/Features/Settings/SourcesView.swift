import DaijinCore
import SwiftUI

/// The pages behind the ways payments come in. By value, like Settings around them and the entries
/// inside them: a stack that mixes values with views goes back to the wrong page.
enum SourceRoute: Hashable {
    case gmail, applePay, statements
    case statement(StatementImport.ID)
    case messages(SourceChannel)
}

/// The same page on its own, for whoever has none on yet.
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

/// The ways payments come in by themselves, in everyday words and only those
/// this person can have. Each is optional and stands on its own.
struct SourcesView: View {
    /// Closes Settings and shows Review.
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @State private var showsMore = false

    private enum Way: String, Identifiable {
        case applePay = "apple-pay", gmail, sms = "bank-sms", statements
        case mail, bankNotices = "bank-notifications", walletNotices = "wallet-notifications"

        var id: Self { self }

        /// Reads what Axis or HSBC write. The others work with any card.
        var needsKnownBank: Bool { self != .applePay && self != .walletNotices }

        var name: String {
            switch self {
            case .applePay: "When I pay with Apple Pay"
            case .gmail: "Bank emails in Gmail"
            case .sms: "Bank text messages"
            case .statements: "Older payments from a statement"
            case .mail: "Bank emails in the Mail app"
            case .bankNotices: "Notifications from my bank’s app"
            case .walletNotices: "Notifications from Wallet"
            }
        }

        var symbol: String {
            switch self {
            case .applePay: "wave.3.right"
            case .gmail, .mail: "envelope"
            case .sms: "message"
            case .statements: "doc.text"
            case .bankNotices, .walletNotices: "bell"
            }
        }

        var tint: Tint {
            switch self {
            case .applePay, .walletNotices: .iris
            case .gmail, .mail: .rose
            case .sms, .bankNotices: .leaf
            case .statements: .honey
            }
        }
    }

    var body: some View {
        page
            .lockedByMoney()
            .navigationDestination(for: SourceRoute.self) { destination($0).lockedByMoney() }
            .navigationTitle(Setting.sources.name)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await model.gmail.load()
                await model.wallet.load()
                for messages in model.messages { await messages.load() }
                await model.statements.load()
            }
    }

    private var page: some View {
        Page {
            if asksForBank { bank }
            ForEach(first) { row($0) }
            if !rest.isEmpty {
                DisclosureGroup(isExpanded: $showsMore) {
                    ForEach(rest) { row($0) }
                } label: {
                    Text("More ways").frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
                        // On the label: on the group it would take the place of every name inside.
                        .accessibilityIdentifier("more-ways")
                }
                .tint(Color.secondaryInk)
            }
            Text(model.preferences.bank == .other && asksForBank
                ? "Daijin can’t read messages from other banks yet. Apple Pay works with any card, and you can add a payment yourself in Money."
                : "One is enough. The same payment from two of them counts once.")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.medium)
        }
        .motion(Motion.move, value: first + rest)
    }

    // MARK: - Which ways

    /// Not once a way that reads a bank is on: that is the answer.
    private var asksForBank: Bool { !ways.contains { $0.needsKnownBank && isOn($0) } }

    private var ways: [Way] {
        var all: [Way] = [.applePay]
        if model.gmail.isAvailable { all.append(.gmail) }
        all.append(.sms)
        all.append(.statements)
        if model.mail.isSupported { all.append(.mail) }
        if model.bankNotices.isSupported { all.append(.bankNotices) }
        if model.walletNotices.isSupported { all.append(.walletNotices) }
        return all
    }

    private var offered: [Way] {
        ways.filter { isOn($0) || !$0.needsKnownBank || !asksForBank || model.preferences.bank != .other }
    }

    /// Apple Pay, the easiest way to hear from the bank, a statement, and whatever is on.
    private var first: [Way] {
        let easiest: Way = model.gmail.isAvailable ? .gmail : .sms
        return offered.filter { $0 == .applePay || $0 == easiest || $0 == .statements || isOn($0) }
    }

    private var rest: [Way] { offered.filter { !first.contains($0) } }

    private var bank: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text("Which bank do you use?").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            WrappingRow(spacing: Space.small) {
                ForEach(Preferences.Bank.allCases) { bank in
                    let isChosen = model.preferences.bank == bank
                    Button { model.preferences.bank = isChosen ? nil : bank } label: { ChoiceChip(title: bank.name, isOn: isChosen) }
                        .buttonStyle(ChipStyle())
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                        .accessibilityIdentifier("bank-\(bank.rawValue)")
                }
            }
        }
        .padding(.vertical, Space.medium)
        .environment(\.pageTint, Setting.sources.tint)
    }

    // MARK: - Rows

    private func row(_ way: Way) -> some View {
        NavigationLink(value: route(way)) {
            HStack(spacing: Space.medium) {
                IconSlot(way.symbol, tint: way.tint)
                FigureRow(name: way.name, figure: status(way))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(way.rawValue)
    }

    private func route(_ way: Way) -> SourceRoute {
        switch way {
        case .applePay: .applePay
        case .gmail: .gmail
        case .sms: .messages(.sms)
        case .statements: .statements
        case .mail: .messages(.mail)
        case .bankNotices: .messages(.bankNotice)
        case .walletNotices: .messages(.walletNotice)
        }
    }

    @ViewBuilder
    private func destination(_ route: SourceRoute) -> some View {
        switch route {
        case .gmail: GmailView(openReview: openReview)
        case .applePay: ApplePayView(openReview: openReview)
        case .statements: StatementsView(openReview: openReview)
        case .statement(let id): StatementView(id: id, openReview: openReview)
        case .messages(let channel):
            if let messages = model.messages.first(where: { $0.channel == channel }) { MessagesView(messages: messages, openReview: openReview) }
        }
    }

    // MARK: - How each stands

    private func isOn(_ way: Way) -> Bool {
        switch way {
        case .applePay: model.wallet.isOn
        case .gmail: model.gmail.isConnected
        case .sms: model.sms.isOn
        case .statements: !model.statements.reports.isEmpty
        case .mail: model.mail.isOn
        case .bankNotices: model.bankNotices.isOn
        case .walletNotices: model.walletNotices.isOn
        }
    }

    private func status(_ way: Way) -> String {
        switch way {
        case .applePay: status(model.wallet.summary)
        case .gmail: gmailStatus
        case .sms: status(model.sms.summary)
        case .statements: statementStatus
        case .mail: status(model.mail.summary)
        case .bankNotices: status(model.bankNotices.summary)
        case .walletNotices: status(model.walletNotices.summary)
        }
    }

    private func status(_ summary: SourceSummary?) -> String {
        guard let summary else { return "Off" }
        if summary.sinceConnecting == 0 { return "Waiting" }
        return summary.toReview > 0 ? "\(summary.toReview) to check" : "On"
    }

    private var statementStatus: String {
        let count = model.statements.reports.count
        return count == 0 ? "None" : "\(count) added"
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
}
