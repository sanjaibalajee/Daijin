import DaijinCore
import SwiftUI

/// A card bill: read from an email and waiting for a yes, typed by the user, or
/// already saved. Everything on it can be corrected.
struct BillEditor: View {
    enum Subject {
        case proposal(BillProposal)
        case saved(BillStatus)
        case new(Account.ID)
        /// Read from a message the user pasted.
        case read(BillNotice)
    }

    var subject: Subject
    /// Called once the bill is saved.
    var onSave: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @State private var accountID: Account.ID?
    @State private var amountText = ""
    @State private var minimumText = ""
    @State private var due = Date.now
    @State private var issued: Date?
    @State private var adding: Account?
    @State private var isPrepared = false
    @State private var offersReminder = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                Group {
                    AmountField(text: $amountText, isFocused: $isFocused)
                    if minimum == nil {
                        Text("Check the smaller amount. It can’t be above the bill.").type(.sub)
                    }
                    LabeledContent("Pay at least") {
                        if !minimumText.isEmpty { Text("₹").foregroundStyle(.primary).accessibilityHidden(true) }
                        TextField("Optional", text: $minimumText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .accessibilityIdentifier("minimum")
                    }
                }
                .frame(minHeight: Row.height)
                Group {
                    DatePicker("Due", selection: $due, displayedComponents: .date)
                        .accessibilityIdentifier("due")
                    if let issued {
                        DatePicker("Statement", selection: Binding(get: { issued }, set: { self.issued = $0 }), in: ...lastStatementDay, displayedComponents: .date)
                    } else {
                        Button("Add the statement date") {
                            issued = min(Self.calendar.date(byAdding: .day, value: -20, to: due) ?? due, lastStatementDay)
                        }
                        .accessibilityIdentifier("add-statement-day")
                    }
                }
                // A bank's day, wherever the iPhone is.
                .environment(\.timeZone, .india)
                .environment(\.calendar, Self.calendar)
                .frame(minHeight: Row.height)
                card
                if !earlier.isEmpty {
                    Gap()
                    ForEach(earlier) { bill in
                        FigureRow(name: "Due \(bill.dueAt.bankDay)", figure: bill.total.formatted())
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("earlier-bill")
                    }
                }
                if case .saved(let status) = subject {
                    Button("Remove bill", role: .destructive) { drop([status.id], "Bill removed") }
                        .foregroundStyle(.red)
                        .frame(minHeight: Row.height)
                        .accessibilityIdentifier("remove-bill")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: proposal == nil ? .cancellationAction : .topBarTrailing) { Button(proposal == nil ? "Cancel" : "Later") { flow.later(or: dismiss) } }
                if proposal == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).disabled(draft == nil).accessibilityIdentifier("save-bill")
                    }
                }
            }
            .asks(proposal != nil) {
                VStack(spacing: Space.small) {
                    WideButton(accountID == nil ? "Choose a card" : earlier.isEmpty ? "Save bill" : "Save \(earlier.count + 1) bills", action: save)
                        .disabled(draft == nil)
                        .accessibilityIdentifier("save-bill")
                    if let proposal {
                        QuietButton(earlier.isEmpty ? "Don’t add this" : "Don’t add these") {
                            drop([proposal.bill.id] + proposal.earlier.map(\.id), "Left out")
                        }
                        .accessibilityIdentifier("dismiss-bill")
                    }
                }
            }
            .sheet(item: $adding) { account in
                AccountEditor(account: account, isNew: true) { accountID = $0 }
            }
            .onAppear(perform: prepare)
            .alert("Remind you 3 days before a bill is due?", isPresented: $offersReminder) {
                Button("Remind me") {
                    Task {
                        await SystemQuestion.during { await model.dueReminder.turnOn(.suggested, calendar: model.calendar) }
                        flow.answered(or: dismiss)
                    }
                }
                Button("Not now", role: .cancel) { flow.answered(or: dismiss) }
            } message: {
                Text("It never says how much, or for which card.")
            }
            .onChange(of: due) { if let issued, issued > lastStatementDay { self.issued = lastStatementDay } }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    @ViewBuilder
    private var card: some View {
        if needsCard {
            Gap()
            Group {
                AccountChoices(accounts: cards, selection: $accountID)
                Button { adding = hint.map(Account.named(by:)) ?? Account(name: "", kind: .creditCard, createdAt: .now) } label: { NewAccountLabel() }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("new-account")
            }
            .frame(minHeight: Row.height)
        } else if cards.count > 1 {
            Picker("Card", selection: $accountID) {
                ForEach(cards) { Text($0.fullName).tag(Account.ID?.some($0.id)) }
            }
            .frame(minHeight: Row.height)
        }
    }

    // MARK: - What is on screen

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .india
        return calendar
    }()

    private var proposal: BillProposal? { if case .proposal(let proposal) = subject { proposal } else { nil } }
    /// The card as the bank's message wrote it.
    private var hint: AccountHint? {
        switch subject {
        case .proposal(let proposal): proposal.bill.hint
        case .read(let notice): notice.hint
        case .saved, .new: nil
        }
    }

    /// Nothing says yet which card it is for.
    private var needsCard: Bool {
        switch subject {
        case .proposal(let proposal): proposal.card == nil
        case .read(let notice): !cards.contains { $0.lastFour != nil && $0.lastFour == notice.hint.digits }
        case .saved, .new: false
        }
    }

    private var earlier: [CardBill] { proposal?.earlier ?? [] }

    private var title: String {
        switch subject {
        case .proposal(let proposal): proposal.name
        case .read(let notice): notice.hint.billTitle
        case .saved, .new: model.accounts.first { $0.id == accountID }.map { "\($0.name) bill" } ?? "Card bill"
        }
    }

    /// An archived card stays selectable for a bill it already has.
    private var cards: [Account] { model.accounts.filter { $0.kind == .creditCard && (!$0.isArchived || $0.id == accountID) } }

    /// A bill comes after its statement, and nobody has one from tomorrow.
    private var lastStatementDay: Date { min(due, model.now) }

    /// `nil` when the text is unclear, which must not be saved as no minimum.
    private var minimum: Money?? {
        if minimumText.trimmingCharacters(in: .whitespaces).isEmpty { return .some(nil) }
        guard let money = AmountInput.typed(minimumText), money.minorUnits <= (AmountInput.typed(amountText) ?? money).minorUnits else { return nil }
        return .some(money)
    }

    private var draft: BillDraft? {
        guard let accountID, let total = AmountInput.typed(amountText), let minimum else { return nil }
        return BillDraft(accountID: accountID, total: total, minimum: minimum, due: due, issued: issued, calendar: Self.calendar)
    }

    private func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        switch subject {
        case .proposal(let proposal):
            fill(from: proposal.bill)
            accountID = proposal.card?.id
        case .saved(let status):
            fill(from: status.bill)
        case .new(let id):
            accountID = id
            due = Self.calendar.date(byAdding: .day, value: 14, to: model.now) ?? model.now
            isFocused = true
        case .read(let notice):
            // The only card of that bank without a number can be this one.
            let same = cards.filter { $0.issuer == notice.hint.issuer && $0.lastFour == nil }
            accountID = (cards.first { $0.lastFour != nil && $0.lastFour == notice.hint.digits } ?? (same.count == 1 ? same[0] : nil))?.id
            amountText = AmountInput.fieldText(for: notice.total)
            minimumText = notice.minimum.map(AmountInput.fieldText) ?? ""
            due = notice.dueAt
            issued = notice.issuedAt
        }
    }

    private func fill(from bill: CardBill) {
        accountID = bill.accountID
        amountText = AmountInput.fieldText(for: bill.total)
        minimumText = bill.minimum.map(AmountInput.fieldText) ?? ""
        due = bill.dueAt
        issued = bill.issuedAt
    }

    // MARK: - Saving

    private func save() {
        guard let draft else { return }
        let others = earlier.map(\.id), now = model.now
        let id: CardBill.ID? = switch subject {
        case .proposal(let proposal): proposal.bill.id
        case .saved(let status): status.id
        case .new, .read: nil
        }
        finish(others.isEmpty ? "Bill saved" : "\(others.count + 1) bills saved", isSaving: true) {
            try await $0.saveBill(draft, replacing: id, alongWith: others, now: now)
        }
    }

    private func drop(_ ids: [CardBill.ID], _ message: String) {
        let now = model.now
        finish(message) { try await $0.dismissBills(ids, now: now) }
    }

    private func finish(_ message: String, isSaving: Bool = false, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        Task {
            guard await model.perform(message, { try await change($0) }) else { return }
            if isSaving { onSave() }
            if isSaving, mayOfferReminder {
                UserDefaults.standard.set(true, forKey: Self.offeredKey)
                offersReminder = true
            } else {
                flow.answered(or: dismiss)
            }
        }
    }

    private static let offeredKey = "offeredBillReminder"

    /// Once, with the first bill that is still to come, and never about the sample.
    private var mayOfferReminder: Bool {
        !model.isDemo && due > model.now && model.dueReminder.reminder == nil && !UserDefaults.standard.bool(forKey: Self.offeredKey)
    }
}

extension BillProposal {
    /// "HSBC Live bill", or the bank's name while the card isn't known.
    var name: String { card.map { "\($0.name) bill" } ?? bill.hint?.billTitle ?? "Card bill" }
}

extension AccountHint {
    /// "HSBC card bill"
    var billTitle: String { issuer == .other ? "Card bill" : "\(issuer.shortName) card bill" }
}
