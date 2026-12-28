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
    /// Made when the payment is added: the message names a card that is new here.
    @State private var newAccount: Account?
    @State private var bill: Bill?
    @State private var isBillSaved = false

    private struct Bill: Identifiable {
        let id = UUID()
        var notice: BillNotice
    }
    @State private var pastes = 0

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                if let payment {
                    PaymentRow(payment: payment).accessibilityIdentifier("pasted-payment")
                    if payment.isEventTimeExact {
                        FigureRow(name: "When", figure: payment.eventAt.stamp).accessibilityElement(children: .combine)
                    } else {
                        DatePicker("When", selection: date, in: ...max(Date.now, payment.eventAt)).tint(.gray).frame(minHeight: Row.height)
                    }
                    // One that is new here goes by its number, to compare with the message.
                    if let account = needsAccount || newAccount != nil
                        ? payment.accountHint?.title ?? newAccount?.fullName : model.accounts.first(where: { $0.id == accountID })?.fullName {
                        FigureRow(name: "Paid from", figure: newAccount == nil ? account : "\(account), new").accessibilityElement(children: .combine)
                    }
                    if needsAccount {
                        Group {
                            AccountChoices(accounts: accounts(for: payment.accountHint), selection: $accountID)
                            Button { adding = payment.accountHint.map(Account.named(by:)) } label: { NewAccountLabel() }
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("new-account")
                        }
                        .frame(minHeight: Row.height)
                    }
                    if let alreadyHere {
                        Gap()
                        Text("Already in Daijin").fontWeight(.semibold).frame(minHeight: Row.height)
                        EntryRowView(row: alreadyHere, showsDate: true)
                    }
                } else if let problem {
                    Text(problem).padding(.vertical, Space.medium).accessibilityIdentifier("paste-problem")
                }
            }
            .overlay {
                if payment == nil, problem == nil {
                    // Made up, and what a bank's message looks like.
                    VStack(spacing: Space.medium) {
                        CatNote("“INR 425.00 spent on Axis Bank Card XX0027 at KAAPI KADAI”", .letter, width: 148)
                            .accessibilityLabel("For example: INR 425 spent on Axis Bank card ending 0027 at Kaapi Kadai")
                        Text("Daijin reads Axis Bank and HSBC so far.").type(.sub)
                    }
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
                    VStack(spacing: Space.small) {
                        // The system's own button, so nothing is read before this tap.
                        PasteButton(payloadType: String.self) { read($0.first ?? "") }
                            .buttonBorderShape(.capsule)
                            .tint(.primary)
                            .accessibilityIdentifier("paste")
                        if problem != nil { QuietButton("Add it by hand") { dismiss() } }
                    }
                }
            }
            .task(id: Shown(paste: pastes, date: payment?.eventAt)) { await preview() }
            .sheet(item: $adding) { account in
                AccountEditor(account: account, isNew: true) { accountID = $0 }
            }
            // It has a page of its own, already filled in.
            .sheet(item: $bill) {
                guard isBillSaved else { return }
                dismiss()
                onAdded()
            } content: { bill in
                BillEditor(subject: .read(bill.notice)) { isBillSaved = true }
            }
        }
        .lockedByMoney()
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
        case .bill(let notice):
            bill = Bill(notice: notice)
        case .ignored(let reason):
            problem = Self.explanation(reason)
        }
    }

    private func preview() async {
        guard let payment, let store = model.personalStore else { return }
        do {
            let preview = try await store.preview(payment)
            settle(preview.accountID, of: payment)
            alreadyHere = preview.alreadyHere
        } catch {
            model.report(error)
        }
    }

    /// Which account it is filed under. Only a real doubt is asked about.
    private func settle(_ found: Account.ID?, of payment: ObservationCandidate) {
        newAccount = nil
        needsAccount = false
        if let found { return accountID = found }
        switch payment.accountHint.map({ NewAccount($0, among: model.accounts) }) ?? .unclear {
        case .known(let id): accountID = id
        case .new(let account):
            newAccount = account
            accountID = account.id
        case .unclear: needsAccount = true
        }
    }

    private func add(asAnother: Bool = false) {
        guard let payment, let accountID else { return }
        let newAccount = newAccount
        Task {
            let saved = await model.perform(newAccount.map { "Added, with \($0.fullName)" } ?? "Added") { store in
                if let newAccount { try await store.saveAccount(newAccount) }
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
        case .unrelated: "Daijin can’t read this bank yet, only Axis Bank and HSBC. You can add the payment by hand."
        case .notAPayment, .gone: "There is no payment in that message."
        case .unreadable: "Daijin can’t read that message. Add the payment by hand."
        }
    }
}
