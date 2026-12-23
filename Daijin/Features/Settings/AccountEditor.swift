import DaijinCore
import SwiftUI

struct AccountEditor: View {
    @State var account: Account
    var isNew: Bool
    /// Called with the account once it is saved.
    var onSave: (Account.ID) -> Void = { _ in }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lastFour = ""
    @State private var hasEntries = true
    @State private var owedText = ""

    var body: some View {
        NavigationStack {
            Page {
                Section {
                    TextField("Name", text: $account.name)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("account-name")
                    Picker("Type", selection: $account.kind) {
                        Text("Credit card").tag(Account.Kind.creditCard)
                        Text("Bank account").tag(Account.Kind.bank)
                        Text("Cash").tag(Account.Kind.cash)
                    }
                    .disabled(!isNew && hasEntries)
                    if account.kind != .cash {
                        Picker("Bank", selection: $account.issuer) {
                            Text("Not set").tag(Account.Issuer?.none)
                            ForEach(Account.Issuer.allCases, id: \.self) {
                                Text($0.displayName).tag(Account.Issuer?.some($0))
                            }
                        }
                        LabeledContent("Last 4 digits") {
                            TextField("Optional", text: $lastFour)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                        .onChange(of: lastFour) { _, typed in
                            let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(4))
                            if digits != typed { lastFour = digits }
                        }
                    }
                }

                if account.kind == .creditCard {
                    Section {
                        LabeledContent("Already owed") {
                            TextField("₹0", text: $owedText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                        }
                    }
                }

                if !isNew {
                    Section {
                        Button(account.isArchived ? "Use this account again" : "Archive") {
                            toggleArchived()
                        }
                        .disabled(isLastActiveAccount)
                        if !hasEntries {
                            Button("Delete", role: .destructive, action: delete)
                                .disabled(isLastActiveAccount)
                        }
                    } footer: {
                        // Explains the disabled buttons, and nothing else.
                        if isLastActiveAccount { Text("Daijin needs one account.").font(.subheadline) }
                    }
                }
            }
            .navigationTitle(isNew ? "New account" : "Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(account, message: isNew ? "Account added" : "Account saved") }
                        .disabled(!canSave)
                        .accessibilityIdentifier("save-account")
                }
            }
            .onAppear(perform: prepare)
            .task { hasEntries = (try? await model.store?.accountHasEntries(account.id)) ?? true }
        }
        .presentsProblems()
    }

    private func prepare() {
        lastFour = account.lastFour ?? ""
        if account.kind == .creditCard, account.openingBalanceMinor < 0 {
            owedText = AmountInput.fieldText(for: Money.inr(paise: account.openingBalanceMinor).magnitude)
        }
    }

    private var isLastActiveAccount: Bool {
        !account.isArchived && model.spendingAccounts.count <= 1
    }

    /// `nil` when the text is unclear, which must not be saved as nothing owed.
    private var owed: Money? {
        let isZero = owedText.allSatisfy { $0.wholeNumberValue == 0 || $0 == "." || $0 == "," }
        return isZero ? .zero : AmountInput.typed(owedText)
    }

    private var canSave: Bool {
        let isOwedClear = account.kind != .creditCard || owed != nil
        return isOwedClear && !account.name.trimmingCharacters(in: .whitespaces).isEmpty && (account.kind == .cash || lastFour.isEmpty || lastFour.count == 4)
    }

    private func save(_ edited: Account, message: String) {
        var edited = edited
        if edited.kind == .cash {
            edited.issuer = nil
            edited.lastFour = nil
        } else {
            edited.lastFour = lastFour.count == 4 ? lastFour : nil
        }
        if edited.kind == .creditCard {
            guard let owed else { return }
            edited.openingBalanceMinor = -owed.minorUnits
        }
        let saved = edited
        finish(message, then: { onSave(saved.id) }) { try await $0.saveAccount(saved) }
    }

    /// Archives the account as it was saved, without unsaved edits on this form.
    private func toggleArchived() {
        guard var stored = model.accounts.first(where: { $0.id == account.id }) else { return }
        stored.isArchived.toggle()
        let changed = stored
        finish(changed.isArchived ? "Account archived" : "Account restored") { try await $0.saveAccount(changed) }
    }

    private func delete() {
        let id = account.id
        finish("Account deleted") { try await $0.deleteAccount(id) }
    }

    private func finish(
        _ message: String,
        then: @escaping () -> Void = {},
        _ change: @escaping @Sendable (LedgerStore) async throws -> Void
    ) {
        Task {
            let succeeded = await model.perform(message) { store in
                try await change(store)
                return nil
            }
            if succeeded {
                then()
                dismiss()
            }
        }
    }
}
