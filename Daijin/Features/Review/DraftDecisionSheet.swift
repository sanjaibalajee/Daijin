import DaijinCore
import SwiftUI

/// A tap without a clear amount, or a bank message no format fits. It counts once
/// the user adds what is missing.
struct DraftDecisionSheet: View {
    var draft: PaymentDraft
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @State private var amountText = ""
    @State private var merchant = ""
    @State private var accountID: Account.ID?
    /// A tap always pays. A message that couldn't be read may say either.
    @State private var isRefund: Bool?
    @State private var isDiscarding = false
    @FocusState private var isAmountFocused: Bool

    var body: some View {
        NavigationStack {
            Page {
                AmountField(text: $amountText, isFocused: $isAmountFocused)
                TextField("Where", text: $merchant)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .accessibilityIdentifier("merchant")
                if draft.source != .wallet {
                    Picker("It was", selection: $isRefund) {
                        if isRefund == nil { Text("Choose").tag(Bool?.none) }
                        Text("A purchase").tag(Bool?.some(false))
                        Text("A refund").tag(Bool?.some(true))
                    }
                    .accessibilityIdentifier("draft-kind")
                }
                Picker(isRefund == true ? "Paid to" : "Paid from", selection: $accountID) {
                    if accountID == nil { Text("Choose").tag(Account.ID?.none) }
                    ForEach(model.accounts.filter { $0.kind != .cash && (!$0.isArchived || $0.id == draft.accountID) }) {
                        Text($0.fullName).tag(Account.ID?.some($0.id))
                    }
                }
                FigureRow(name: draft.source == .wallet ? "Apple Pay" : draft.source == .notification ? "Shown" : "\(draft.source.title) arrived", figure: draft.eventAt.stamp).accessibilityElement(children: .combine)
            }
            .navigationTitle("How much was it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
            .bottomAction {
                VStack(spacing: Space.small) {
                    WideButton("Add", action: add)
                        .disabled(amount == nil || accountID == nil || isRefund == nil)
                        .accessibilityIdentifier("complete-draft")
                    QuietButton(draft.source == .wallet ? "Not a purchase" : "Not a payment") { isDiscarding = true }
                        .confirmationDialog("Leave this out?", isPresented: $isDiscarding, titleVisibility: .visible) {
                            Button("Leave out", role: .destructive, action: discard)
                        }
                }
            }
            .onAppear {
                merchant = draft.merchantText
                accountID = draft.accountID
                if draft.source == .wallet { isRefund = false }
                isAmountFocused = true
            }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private var amount: Money? { AmountInput.typed(amountText) }

    private func add() {
        guard let amount, let accountID, let isRefund else { return }
        let draft = draft
        let merchant = merchant
        finish("Added \(amount.formatted())") {
            try await $0.complete(draft, amount: amount, merchant: merchant, accountID: accountID, isRefund: isRefund)
        }
    }

    private func discard() {
        let draft = draft
        finish("Left out") { try await $0.discard(draft) }
    }

    private func finish(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> Void) {
        Task {
            let saved = await model.perform(message) { store in
                try await change(store)
                return nil
            }
            if saved { flow.answered(or: dismiss) }
        }
    }
}
