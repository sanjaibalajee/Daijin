import DaijinCore
import SwiftUI

/// Turns a pasted bank message into a payment, once the user has seen what was
/// read. The clipboard is only read when they tap Paste, and the text is gone as
/// soon as it has been read.
struct PasteSheet: View {
    /// Called after something was added.
    var onAdded: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var payment: ObservationCandidate?
    @State private var problem: String?
    @State private var alreadyHere: EntryRow?
    @State private var accountID: Account.ID?
    @State private var needsAccount = false
    @State private var adding: Account?
    @State private var pastes = 0

    var body: some View {
        NavigationStack {
            Page {
                if let payment {
                    PaymentRow(payment: payment).accessibilityIdentifier("pasted-payment")
                    if payment.isEventTimeExact {
                        FigureRow(name: "When", figure: payment.eventAt.stamp).accessibilityElement(children: .combine)
                    } else {
                        DatePicker("When", selection: date, in: ...max(Date.now, payment.eventAt)).tint(.gray)
                    }
                    if let account = needsAccount ? payment.accountHint?.title : model.accounts.first(where: { $0.id == accountID })?.fullName {
                        FigureRow(name: "Paid from", figure: account).accessibilityElement(children: .combine)
                    }
                    if needsAccount {
                        AccountChoices(accounts: accounts(for: payment.accountHint), selection: $accountID)
                        Button { adding = payment.accountHint.map(Account.named) } label: { NewAccountLabel() }
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("new-account")
                    }
                    if let alreadyHere {
                        Gap()
                        Text("Already in Daijin").fontWeight(.semibold).padding(.vertical, Space.small)
                        EntryRowView(row: alreadyHere, showsDate: true)
                    }
                } else if let problem {
                    Text(problem).padding(.vertical, Space.medium).accessibilityIdentifier("paste-problem")
                }
            }
            .overlay {
                if payment == nil, problem == nil {
                    // Made up, and what a bank's message looks like.
                    CatNote("“INR 425.00 spent on Axis Bank Card XX0027 at KAAPI KADAI”", .letter, width: 148)
                        .accessibilityLabel("For example: INR 425 spent on Axis Bank card ending 0027 at Kaapi Kadai")
                }
            }
            .navigationTitle(payment == nil ? "Paste a bank message" : "Read correctly?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .bottomAction {
                if let payment, alreadyHere != nil {
                    VStack(spacing: Space.small) {
                        WideButton("Done") { dismiss() }
                        // The bank gives two payments two references.
                        if payment.referenceValue == nil {
                            QuietButton("Add as another purchase") { add(asAnother: true) }
                        }
                    }
                } else if payment != nil {
                    WideButton(accountID == nil ? "Choose an account" : "Add") { add() }
                        .disabled(accountID == nil)
                        .accessibilityIdentifier("add-pasted")
                } else {
                    // The system's own button, so nothing is read before this tap.
                    PasteButton(payloadType: String.self) { read($0.first ?? "") }
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        .accessibilityIdentifier("paste")
                }
            }
            .task(id: Shown(paste: pastes, date: payment?.eventAt)) { await preview() }
            .sheet(item: $adding) { account in
                AccountEditor(account: account, isNew: true) { accountID = $0 }
            }
        }
        .presentsProblems()
    }

    /// Another time can mean another purchase, so it is looked up again.
    private struct Shown: Equatable {
        var paste: Int
        var date: Date?
    }

    private var date: Binding<Date> {
        Binding(get: { payment?.eventAt ?? .now }, set: { payment?.eventAt = $0 })
    }

    /// A debit card draws on a bank account, whatever its number looks like.
    private func accounts(for hint: AccountHint?) -> [Account] {
        model.spendingAccounts.filter { hint?.instrument == .card ? $0.kind != .cash : $0.kind == .bank }
    }

    private func read(_ text: String) {
        problem = nil
        switch BankPaste.read(text) {
        case .payment(let candidate):
            payment = candidate
            pastes += 1
            accountID = nil
        case .bill:
            problem = "That is a card bill. Add it on the card’s page."
        case .ignored(let reason):
            problem = Self.explanation(reason)
        }
    }

    private func preview() async {
        guard let payment, let store = model.personalStore else { return }
        do {
            let preview = try await store.preview(payment)
            accountID = preview.accountID ?? accountID
            needsAccount = preview.accountID == nil
            alreadyHere = preview.alreadyHere
        } catch {
            model.report(error)
        }
    }

    private func add(asAnother: Bool = false) {
        guard let payment, let accountID else { return }
        Task {
            let saved = await model.perform("Added") { store in
                _ = try await store.add(payment, to: accountID, asAnother: asAnother)
                return nil
            }
            guard saved else { return }
            // A pasted email keeps the ledger out of backups, like any other.
            await model.ledgerChangedOutside()
            dismiss()
            onAdded()
        }
    }

    private static func explanation(_ reason: IgnoredReason) -> String {
        switch reason {
        case .oneTimePassword: "That is a one-time code. Nothing to add."
        case .decline: "That payment didn’t go through. Nothing to add."
        case .upcoming: "That hasn’t been paid yet. Nothing to add."
        case .cardRepayment, .statement: "That is about a card bill, not a purchase. Nothing to add."
        case .moneyIn: "That is money coming in. Nothing to add."
        case .unrelated: "That isn’t a message from Axis or HSBC."
        case .notAPayment, .gone: "There is no payment in that message."
        case .unreadable: "Daijin can’t read that message. Add the payment by hand."
        }
    }
}
