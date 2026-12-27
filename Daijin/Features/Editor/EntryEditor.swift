import DaijinCore
import SwiftUI

/// Adds or edits one payment: how much, where, what for. What paid for it stands
/// just above the keyboard, and rarer kinds are in the menu.
struct EntryEditor: View {
    enum Mode {
        case add
        case edit(EntryRow)
    }

    var mode: Mode

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var likely: [SpendingCategory.ID] = []
    @State private var showsAllCategories = false
    @FocusState private var isAmountFocused: Bool
    @FocusState private var isMerchantFocused: Bool

    var body: some View {
        NavigationStack {
            Page {
                amountSection
                if kind.isCategorizable { categorySection }
                if kind.isMovement, !isEditingMovement { movementSection }
                DatePicker("Date", selection: $date, in: ...max(model.clock, date))
                    // The calendar draws white on the tint, so black and white can't work.
                    .tint(.gray)
                TextField("Note", text: $note, prompt: Text("Note").foregroundStyle(Color.secondaryInk), axis: .vertical)
                    .lineLimit(1...4)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { if !kind.isMovement { paidFrom } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if showsKindPicker {
                    ToolbarItem(placement: .topBarTrailing) { kindMenu }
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
        .lockedByMoney()
        .presentsProblems()
        .interactiveDismissDisabled(isPrepared && !isEditing && !amountText.isEmpty)
    }

    // MARK: - Sections

    /// What it is, when it isn't simply spent, and the other way to add one.
    private var kindMenu: some View {
        Menu("More", systemImage: "ellipsis") {
            Picker("Type", selection: $kind) {
                Text("Spent").tag(LedgerEntry.Kind.purchase)
                Text("Refund").tag(LedgerEntry.Kind.refund)
                if !isEditing {
                    if hasCard { Text("Card bill").tag(LedgerEntry.Kind.cardRepayment) }
                    if model.spendingAccounts.count > 1 { Text("Between my accounts").tag(LedgerEntry.Kind.ownTransfer) }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if !isEditing, !model.isDemo {
                Button("Paste a bank message", systemImage: "doc.on.clipboard") { isPasting = true }
                    .accessibilityIdentifier("open-paste")
            }
        }
        .accessibilityIdentifier("entry-more")
    }

    private var title: String {
        guard !isEditing else { return "Edit" }
        return switch kind {
        case .refund: "Refund"
        case .cardRepayment: "Card bill"
        case .ownTransfer: "Between my accounts"
        default: model.isDemo ? "Add to sample" : "Add"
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

    /// The few most likely ones in one row, and all of them a tap away.
    private var categorySection: some View {
        Section {
            if showsAllCategories {
                CategoryGrid(selection: Binding { shownCategoryID } set: { chosenCategory.wrappedValue = $0 }).padding(.vertical, Space.half)
            } else {
                LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.adaptive(minimum: 132), alignment: .top)] : Array(repeating: GridItem(.flexible(), spacing: Space.half, alignment: .top), count: 5)) {
                    ForEach(quickCategories) { category in
                        let isChosen = shownCategoryID == category.id
                        Button {
                            chosenCategory.wrappedValue = isChosen ? nil : category.id
                        } label: {
                            CategorySticker(category: category, isSelected: isChosen).frame(maxWidth: .infinity).contentShape(.rect)
                        }
                        .accessibilityLabel(category.name)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                    Button { showsAllCategories = true } label: { MoreSticker().frame(maxWidth: .infinity).contentShape(.rect) }
                        .accessibilityLabel("All categories")
                        .accessibilityIdentifier("all-categories")
                }
                .buttonStyle(.plain)
                .padding(.vertical, Space.half)
                .sensoryFeedback(Haptic.selection, trigger: categoryID)
            }
        }
    }

    private var movementSection: some View {
        Section {
            if kind == .cardRepayment {
                accountPicker("Card", selection: $accountID, options: model.spendingAccounts.filter { $0.kind == .creditCard })
                accountPicker(
                    "Paid from",
                    selection: $counterpartID,
                    options: model.spendingAccounts.filter { $0.kind != .creditCard },
                    emptyTitle: "Not tracked"
                )
            } else {
                accountPicker("From", selection: $accountID, options: model.spendingAccounts)
                accountPicker("To", selection: $counterpartID, options: model.spendingAccounts.filter { $0.id != accountID })
            }
        }
    }

    /// Which account paid and how, on glass just above the keyboard.
    private var paidFrom: some View {
        ScrollView(.horizontal) {
            GlassGroup {
                HStack(spacing: Space.small) {
                    Menu {
                        accountPicker(accountTitle, selection: $accountID, options: selectableAccounts).pickerStyle(.inline)
                    } label: {
                        chip {
                            if let account { AccountDot(account: account) }
                            Text(account?.name ?? "Choose an account")
                        }
                    }
                    .accessibilityLabel(accountTitle)
                    .accessibilityValue(account?.fullName ?? "Not chosen")
                    .accessibilityIdentifier("paid-from")
                    if methodOptions.count > 1 {
                        Menu {
                            Picker("Paid with", selection: $method) {
                                ForEach(methodOptions, id: \.self) { Text($0.title(on: accountKind ?? .bank)).tag($0) }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            chip { Text(method.title(on: accountKind ?? .bank)) }
                        }
                        .accessibilityLabel("Paid with")
                        .accessibilityValue(method.title(on: accountKind ?? .bank))
                        .accessibilityIdentifier("paid-with")
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollClipDisabled()
    }

    private func chip(@ViewBuilder _ label: () -> some View) -> some View {
        HStack(spacing: Space.small) {
            label()
            Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(Color.secondaryInk)
        }
        .font(TextRole.sub.font)
        .foregroundStyle(.primary)
        .padding(.horizontal, Space.medium)
        .frame(minHeight: Row.target)
        .contentShape(.capsule)
        .floatingSurface(isInteractive: true)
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

    /// What the shop's name says, from the user's own answers or a guess. Nothing for
    /// a payment being edited whose shop stays the same.
    private var suggestedCategoryID: SpendingCategory.ID? {
        guard !isCategoryChosen, editedRow.map({ $0.entry.merchantName != merchant }) ?? true else { return nil }
        return automaticCategory?.id ?? MerchantIdentity(name: merchant).suggestedCategoryID
    }

    /// The one that is marked, and so the one that is saved.
    private var shownCategoryID: SpendingCategory.ID? { categoryID ?? suggestedCategoryID }

    /// The likeliest four stay where they are. One that isn't among them takes the last place.
    private var quickCategories: [SpendingCategory] {
        var ids = likely
        if let shown = shownCategoryID, !ids.contains(shown) { ids = Array(ids.dropLast()) + [shown] }
        return ids.compactMap { id in model.categories.first { $0.id == id } }
    }

    /// An archived account stays selectable for an entry that already uses it.
    private var selectableAccounts: [Account] {
        model.accounts.filter { !$0.isArchived || $0.id == editedRow?.account.id }
    }

    private var methodOptions: [LedgerEntry.PaymentMethod] {
        accountKind.map(LedgerEntry.PaymentMethod.options(for:)) ?? []
    }

    private var account: Account? { model.accounts.first { $0.id == accountID } }
    private var accountKind: Account.Kind? { account?.kind }
    private var accountTitle: String { kind == .refund ? "Refunded to" : "Paid from" }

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
            date = model.clock
            useLastAccount()
            isAmountFocused = true
        }
        likely = Self.likely(in: model)
        isPrepared = true
    }

    /// What this month was spent on most, then what most people start with.
    private static func likely(in model: AppModel) -> [SpendingCategory.ID] {
        let often = model.report?.categories.compactMap(\.category?.id) ?? []
        var ids: [SpendingCategory.ID] = []
        let usual = [SpendingCategory.cafes, SpendingCategory.groceries, SpendingCategory.transport, SpendingCategory.foodDelivery]
        for id in often + usual where !ids.contains(id) { ids.append(id) }
        return Array(ids.prefix(4))
    }

    /// Whoever paid by UPI last time most likely did so again. Cash at first.
    private func useLastAccount() {
        let accounts = model.spendingAccounts
        if !model.isDemo, let last = LastPaidFrom.remembered, accounts.contains(where: { $0.id == last.account }) {
            accountID = last.account
            method = last.method
        } else {
            accountID = (accounts.first { $0.kind == .cash } ?? accounts.first)?.id
        }
        normalizeMethod()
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
            useLastAccount()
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
            categoryID: kind.isCategorizable ? shownCategoryID : nil,
            isCategoryChosen: isCategoryChosen,
            accountID: accountID,
            counterpartAccountID: kind.isMovement ? counterpartID : nil,
            paymentMethod: kind.isMovement ? .bankTransfer : method,
            occurredAt: date,
            note: note
        )
        let editedID = editedRow?.id
        if !isEditing, !model.isDemo, !kind.isMovement { LastPaidFrom.remembered = LastPaidFrom(account: accountID, method: method) }
        let corrected = correctedCategory(of: draft)
        // Marked by the shop's name alone. A rule of the user's that is only just being
        // looked up goes first.
        let isGuess = categoryID == nil && draft.categoryID != nil
        Task {
            let saved = await model.perform(editedID == nil ? "Added \(amount.formatted())" : "Changes saved") { store in
                var draft = draft
                if isGuess, try await store.automaticCategory(forMerchant: draft.merchantName) != nil { draft.categoryID = nil }
                return if let editedID {
                    try await store.update(editedID, with: draft).undo
                } else {
                    try await store.add(draft).undo
                }
            }
            if saved, let editedID, let corrected {
                await model.perform("Always \(corrected.name) for \(draft.merchantName) now") { store in
                    try await store.categorize(editedID, as: corrected.id, scope: .rememberForMerchant).undo
                }
            }
            isSaving = false
            if saved { dismiss() }
        }
    }

    /// The category the user put right, if its shop can be told apart from others.
    private func correctedCategory(of draft: EntryDraft) -> SpendingCategory? {
        guard let row = editedRow, draft.kind == .purchase, isCategoryChosen, draft.categoryID != row.entry.categoryID,
              MerchantIdentity(name: draft.merchantName).canBeRemembered
        else { return nil }
        return model.categories.first { $0.id == draft.categoryID }
    }
}

/// "More", drawn like the categories beside it.
private struct MoreSticker: View {
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 48

    var body: some View {
        VStack(spacing: Space.half) {
            Image(systemName: "ellipsis")
                .foregroundStyle(Tint.stone.color)
                .frame(width: circle, height: circle)
                .background(Tint.stone.soft, in: .circle)
            Text("More").font(TextRole.sub.font)
        }
    }
}

/// What the last payment added by hand was paid with. Only which one, never how much.
private struct LastPaidFrom {
    var account: Account.ID
    var method: LedgerEntry.PaymentMethod

    private static let accountKey = "lastPaidFrom", methodKey = "lastPaidWith"

    static var remembered: LastPaidFrom? {
        get {
            let defaults = UserDefaults.standard
            guard let account = defaults.string(forKey: accountKey), let method = defaults.string(forKey: methodKey).flatMap(LedgerEntry.PaymentMethod.init(rawValue:))
            else { return nil }
            return LastPaidFrom(account: Account.ID(account), method: method)
        }
        set {
            UserDefaults.standard.set(newValue?.account.rawValue, forKey: accountKey)
            UserDefaults.standard.set(newValue?.method.rawValue, forKey: methodKey)
        }
    }
}
