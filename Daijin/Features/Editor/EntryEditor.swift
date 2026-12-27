import DaijinCore
import SwiftUI

/// Adds or edits one entry. Opens ready for a quick cash amount.
struct EntryEditor: View {
    enum Mode {
        case add
        case edit(EntryRow)
    }

    var mode: Mode

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = LedgerEntry.Kind.purchase
    @State private var amountText = ""
    @State private var merchant = ""
    @State private var categoryID: SpendingCategory.ID?
    @State private var isCategoryChosen = false
    @State private var automaticCategory: SpendingCategory?
    @State private var accountID: Account.ID?
    @State private var counterpartID: Account.ID?
    @State private var method = LedgerEntry.PaymentMethod.cash
    @State private var date = Date.now
    @State private var note = ""
    @State private var isPrepared = false
    @State private var isSaving = false
    @State private var isPasting = false
    @FocusState private var isAmountFocused: Bool
    @FocusState private var isMerchantFocused: Bool

    var body: some View {
        NavigationStack {
            Page {
                if showsKindPicker { kindPicker }
                amountSection
                if kind.isCategorizable { categorySection }
                if !isEditingMovement { accountSection }
                DatePicker("Date", selection: $date, in: ...max(model.now, date))
                    // The calendar draws white on the tint, so black and white can't work.
                    .tint(.gray)
                TextField("Note", text: $note, prompt: Text("Note").foregroundStyle(Color.secondaryInk), axis: .vertical)
                    .lineLimit(1...4)
                if !isEditing, !model.isDemo {
                    Button("Paste a bank message") { isPasting = true }
                        .accessibilityIdentifier("open-paste")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isEditing ? "Edit" : model.isDemo ? "Add to sample" : "Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        .accessibilityIdentifier("save-entry")
                }
            }
            .sheet(isPresented: $isPasting) { PasteSheet { dismiss() } }
            .onAppear(perform: prepare)
            .task(id: merchant) { await lookUpCategory() }
            .onChange(of: kind) { normalizeAccounts() }
            .onChange(of: accountID) { normalizeMethod() }
            .onChange(of: merchant) { forgetAutomaticCategory() }
        }
        .presentsProblems()
        .interactiveDismissDisabled(isPrepared && !isEditing && !amountText.isEmpty)
    }

    // MARK: - Sections

    private var kindPicker: some View {
        Section {
            Picker("Type", selection: $kind) {
                Text("Spent").tag(LedgerEntry.Kind.purchase)
                Text("Refund").tag(LedgerEntry.Kind.refund)
                if !isEditing {
                    if hasCard { Text("Card bill").tag(LedgerEntry.Kind.cardRepayment) }
                    if model.spendingAccounts.count > 1 { Text("Transfer").tag(LedgerEntry.Kind.ownTransfer) }
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var amountSection: some View {
        Section {
            AmountField(text: $amountText, isFocused: $isAmountFocused)
            if !kind.isMovement {
                TextField("", text: $merchant, prompt: Text(kind == .refund ? "Refund from" : "Where").foregroundStyle(Color.secondaryInk))
                    .accessibilityLabel(kind == .refund ? "Refund from" : "Where")
                    .focused($isMerchantFocused)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .accessibilityIdentifier("merchant")
            }
        }
    }

    private var categorySection: some View {
        Section {
            CategoryGrid(selection: chosenCategory, suggestion: automaticCategory?.id ?? hintedCategoryID)
                .padding(.vertical, Space.half)
        }
    }

    private var accountSection: some View {
        Section {
            switch kind {
            case .cardRepayment:
                accountPicker("Card", selection: $accountID, options: model.spendingAccounts.filter { $0.kind == .creditCard })
                accountPicker(
                    "Paid from",
                    selection: $counterpartID,
                    options: model.spendingAccounts.filter { $0.kind != .creditCard },
                    emptyTitle: "Not tracked"
                )
            case .ownTransfer:
                accountPicker("From", selection: $accountID, options: model.spendingAccounts)
                accountPicker("To", selection: $counterpartID, options: model.spendingAccounts.filter { $0.id != accountID })
            default:
                accountPicker(kind == .refund ? "Refunded to" : "Paid from", selection: $accountID, options: selectableAccounts)
                if methodOptions.count > 1 {
                    Picker("Paid with", selection: $method) {
                        ForEach(methodOptions, id: \.self) { Text($0.title(on: accountKind ?? .bank)).tag($0) }
                    }
                }
            }
        }
    }

    private func accountPicker(
        _ title: String,
        selection: Binding<Account.ID?>,
        options: [Account],
        emptyTitle: String? = nil
    ) -> some View {
        Picker(title, selection: selection) {
            if let emptyTitle { Text(emptyTitle).tag(Account.ID?.none) }
            ForEach(options) { account in
                Text(account.fullName).tag(Account.ID?.some(account.id))
            }
        }
    }

    // MARK: - State

    private var editedRow: EntryRow? {
        if case .edit(let row) = mode { row } else { nil }
    }

    private var isEditing: Bool { editedRow != nil }
    private var isEditingMovement: Bool { editedRow?.entry.kind.isMovement == true }
    private var showsKindPicker: Bool {
        guard let row = editedRow else { return true }
        return row.entry.kind == .purchase || row.entry.kind == .refund
    }
    private var hasCard: Bool { model.spendingAccounts.contains { $0.kind == .creditCard } }
    private var amount: Money? { AmountInput.typed(amountText) }
    private var hintedCategoryID: SpendingCategory.ID? { MerchantIdentity(name: merchant).suggestedCategoryID }

    /// An archived account stays selectable for an entry that already uses it.
    private var selectableAccounts: [Account] {
        model.accounts.filter { !$0.isArchived || $0.id == editedRow?.account.id }
    }

    private var methodOptions: [LedgerEntry.PaymentMethod] {
        accountKind.map(LedgerEntry.PaymentMethod.options(for:)) ?? []
    }

    private var accountKind: Account.Kind? { model.accounts.first { $0.id == accountID }?.kind }

    private var canSave: Bool {
        guard amount != nil, accountID != nil, !isSaving else { return false }
        return kind != .ownTransfer || isEditing || counterpartID != nil
    }

    private func prepare() {
        guard !isPrepared else { return }
        if let row = editedRow {
            kind = row.entry.kind
            // The editor works in rupees. A foreign figure must not pass for them.
            amountText = row.entry.amount.currencyCode == Money.zero.currencyCode
                ? AmountInput.fieldText(for: row.entry.amount.magnitude) : ""
            // Leave an unnamed purchase blank instead of naming it "Purchase".
            merchant = row.entry.merchantKey.isEmpty && row.entry.merchantName == placeholderName(for: row.entry)
                ? "" : row.entry.merchantName
            categoryID = row.entry.categoryID
            accountID = row.entry.accountID
            method = row.entry.paymentMethod
            date = row.entry.occurredAt
            note = row.entry.note
        } else {
            date = model.now
            let cash = model.spendingAccounts.first { $0.kind == .cash }
            accountID = (cash ?? model.spendingAccounts.first)?.id
            normalizeMethod()
            isAmountFocused = true
        }
        isPrepared = true
    }

    private func placeholderName(for entry: LedgerEntry) -> String {
        EntryDraft.placeholderName(kind: entry.kind, paymentMethod: entry.paymentMethod)
    }

    private var chosenCategory: Binding<SpendingCategory.ID?> {
        Binding(get: { categoryID }, set: { categoryID = $0; isCategoryChosen = true })
    }

    /// A category that came from the old shop shouldn't stay highlighted for a
    /// new one. A category the user chose does.
    private func forgetAutomaticCategory() {
        guard isPrepared, !isCategoryChosen, let entry = editedRow?.entry, merchant != entry.merchantName else { return }
        if entry.categorySource != .explicit, categoryID == entry.categoryID { categoryID = nil }
    }

    private func normalizeAccounts() {
        guard isPrepared, !isEditing else { return }
        let accounts = model.spendingAccounts
        switch kind {
        case .cardRepayment:
            accountID = accounts.first { $0.kind == .creditCard }?.id
            counterpartID = accounts.first { $0.kind == .bank }?.id
        case .ownTransfer:
            accountID = (accounts.first { $0.kind == .bank } ?? accounts.first)?.id
            counterpartID = otherAccountID
        default:
            counterpartID = nil
            accountID = (accounts.first { $0.kind == .cash } ?? accounts.first)?.id
        }
    }

    /// Where a transfer most likely goes. Paying a card has its own kind.
    private var otherAccountID: Account.ID? {
        let others = model.spendingAccounts.filter { $0.id != accountID }
        return (others.first { $0.kind != .creditCard } ?? others.first)?.id
    }

    private func normalizeMethod() {
        if kind == .ownTransfer, !isEditing, counterpartID == nil || counterpartID == accountID {
            counterpartID = otherAccountID
        }
        if !methodOptions.contains(method), let first = methodOptions.first { method = first }
    }

    private func lookUpCategory() async {
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, let store = model.store else { return }
        automaticCategory = merchant.isEmpty ? nil : try? await store.automaticCategory(forMerchant: merchant)
    }

    // MARK: - Saving

    private func save() {
        guard let amount, let accountID, !isSaving else { return }
        isSaving = true
        let draft = EntryDraft(
            kind: kind,
            amount: amount,
            // A name typed before switching to a transfer is no longer on screen.
            merchantName: kind.isMovement && !isEditing ? "" : merchant,
            categoryID: kind.isCategorizable ? categoryID : nil,
            isCategoryChosen: isCategoryChosen,
            accountID: accountID,
            counterpartAccountID: kind.isMovement ? counterpartID : nil,
            paymentMethod: kind.isMovement ? .bankTransfer : method,
            occurredAt: date,
            note: note
        )
        let editedID = editedRow?.id
        Task {
            let saved = await model.perform(editedID == nil ? "Added \(amount.formatted())" : "Changes saved") { store in
                if let editedID {
                    try await store.update(editedID, with: draft).undo
                } else {
                    try await store.add(draft).undo
                }
            }
            isSaving = false
            if saved { dismiss() }
        }
    }
}
