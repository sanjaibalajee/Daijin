import DaijinCore
import SwiftUI

struct EntryDetailView: View {
    var entryID: LedgerEntry.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var detail: EntryDetail?
    @State private var isEditing = false
    @State private var isCategorizing = false

    var body: some View {
        Page {
            if let detail {
                header(detail)
                facts(detail)
                Gap()
                evidence(detail)
                related(detail)
                Gap()
                actions(detail)
            }
        }
        .navigationTitle(detail?.row.entry.merchantName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { isEditing = true }
                    .disabled(detail == nil)
                    .accessibilityIdentifier("edit-entry")
            }
        }
        .ledgerBottomBar(showsAdd: false)
        .task(id: model.revision) { await load() }
        .sheet(isPresented: $isEditing) {
            if let detail { EntryEditor(mode: .edit(detail.row)) }
        }
        .sheet(isPresented: $isCategorizing) {
            if let detail { CategoryDecisionSheet(rows: [detail.row], suggestion: detail.row.category?.id) }
        }
    }

    // MARK: - Sections

    private func header(_ detail: EntryDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HeroAmount(money: detail.row.entry.amount.magnitude)
            // Only worth a sentence when the amount isn't simply spending.
            if !detail.row.isCounted || detail.row.entry.kind == .refund {
                Text(detail.row.explanation).foregroundStyle(Color.secondaryInk)
            }
        }
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail-amount")
    }

    @ViewBuilder
    private func facts(_ detail: EntryDetail) -> some View {
        let entry = detail.row.entry
        if entry.kind.isCategorizable {
            Button {
                isCategorizing = true
            } label: {
                FigureRow(name: "Category", figure: detail.row.category?.name ?? "Choose", symbol: detail.row.category?.outline)
            }
            .foregroundStyle(.primary)
            .accessibilityHint(categoryReason(detail) ?? "")
            .accessibilityIdentifier("change-category")
        }
        fact("Account", detail.row.account.fullName)
        if let counterpart = detail.row.counterpart {
            fact(entry.amountMinor < 0 ? "To" : "From", counterpart.fullName)
        }
        fact("Paid with", entry.paymentMethod.title(on: detail.row.account.kind))
        fact("Date", detail.row.when)
        if !entry.note.isEmpty { fact("Note", entry.note) }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        FigureRow(name: title, figure: value).accessibilityElement(children: .combine)
    }

    /// Every record behind this entry. Swipe one away if it is another purchase.
    private func evidence(_ detail: EntryDetail) -> some View {
        ForEach(detail.observations) { observation in
            EvidenceRow(observation: observation, amount: detail.row.entry.amount)
                .swipeActions {
                    if canSplit(detail) { splitButton(observation) }
                }
                .contextMenu {
                    if canSplit(detail) { splitButton(observation) }
                }
                .accessibilityActions {
                    if canSplit(detail) { splitButton(observation) }
                }
        }
    }

    private func splitButton(_ observation: PaymentObservation) -> some View {
        Button("Separate", systemImage: "arrow.triangle.branch") {
            Task {
                await model.perform("Separated into its own purchase") { store in
                    try await store.split(observation.id).undo
                }
            }
        }
        .tint(.gray)
    }

    private func related(_ detail: EntryDetail) -> some View {
        ForEach(detail.related) { related in
            NavigationLink(value: LedgerRoute.entry(related.row.id)) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(title(for: related, in: detail))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryInk)
                    EntryRowView(row: related.row, showsDate: true)
                }
            }
            .navigationLinkIndicatorVisibility(.hidden)
        }
    }

    @ViewBuilder
    private func actions(_ detail: EntryDetail) -> some View {
        let entry = detail.row.entry
        Group {
            if entry.lifecycle == .provisional {
                action("Confirm", "checkmark.circle", done: "Confirmed") { try await $0.confirm(entry.id) }
            }
            if entry.kind == .unresolved || entry.kind.isMovement && detail.row.canBecome(.purchase) {
                action("Count as spending", "bag", done: "Counted as spending") {
                    try await $0.markAsSpending(entry.id, categoryID: nil)
                }
            }
            if [.unresolved, .purchase, .income, .refund].contains(entry.kind), detail.row.canBecome(.ownTransfer) {
                action("My own transfer", "arrow.left.arrow.right", done: "Marked as your own transfer") {
                    try await $0.markAsOwnTransfer(entry.id)
                }
            }
            // A statement can call a card payment a credit, and the other way round.
            if [.refund, .unresolved, .purchase].contains(entry.kind), detail.row.canBecome(.cardRepayment) {
                action("Card bill", "creditcard", done: "Marked as a card bill") { try await $0.markAsCardBill(entry.id) }
            }
            if [.ownTransfer, .refund, .unresolved].contains(entry.kind), detail.row.canBecome(.income) {
                action("Money in", "arrow.down.left", done: "Marked as money in") { try await $0.markAsMoneyIn(entry.id) }
            }
            if [.cardRepayment, .income, .unresolved].contains(entry.kind), detail.row.canBecome(.refund) {
                action("Refund", "arrow.uturn.backward", done: "Marked as a refund") { try await $0.markAsRefund(entry.id) }
            }
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                .foregroundStyle(.red)
                .accessibilityIdentifier("delete-entry")
        }
    }

    private func action(
        _ title: String,
        _ symbol: String,
        done: String,
        _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerChange
    ) -> some View {
        Button(title, systemImage: symbol) {
            Task { await model.perform(done) { try await change($0).undo } }
        }
    }

    // MARK: - Wording

    private func canSplit(_ detail: EntryDetail) -> Bool {
        detail.observations.count > 1 && detail.row.entry.kind.isCategorizable
    }

    private func categoryReason(_ detail: EntryDetail) -> String? {
        switch detail.row.entry.categorySource {
        case .explicit?: "You chose this"
        case .rule?: "Remembered for this shop"
        case .alias?: "Known shop"
        case nil: nil
        }
    }

    private func title(for related: EntryDetail.Related, in detail: EntryDetail) -> String {
        switch related.link.kind {
        case .transferCounterpart: "Other side"
        case .possibleDuplicate: "Same payment?"
        case .possibleTransfer: "Card bill?"
        case .refundOf: related.link.fromEntryID == detail.row.id ? "Refund for" : "Refunded by"
        }
    }

    // MARK: - Work

    private func load() async {
        guard let store = model.store else { return }
        do {
            detail = try await store.detail(for: entryID)
        } catch LedgerError.entryNotFound {
            // Merged, deleted or undone elsewhere.
            dismiss()
        } catch {
            model.problem = "This entry couldn’t be loaded. Go back and try again."
        }
    }

    private func delete() {
        guard let row = detail?.row else { return }
        Task {
            await model.perform("Deleted \(row.entry.merchantName)") { store in
                try await store.delete(row.id).undo
            }
        }
    }
}

private struct EvidenceRow: View {
    var observation: PaymentObservation
    /// What the entry counts as.
    var amount: Money

    var body: some View {
        FigureRow(
            name: observation.source.title,
            figure: observation.amount == amount ? date : "\(observation.amount.magnitude.formatted()), \(date)"
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint(observation.matchReason ?? "")
    }

    /// A statement is about the day the payment was posted.
    private var date: String { observation.source == .statement ? observation.eventAt.bankDay : observation.receivedAt.stamp }
}

extension EntryRow {
    /// A few words on how this entry affects the spending total.
    var explanation: String {
        switch (entry.lifecycle, entry.kind) {
        case (.failed, _): "Failed, not counted"
        case (.scheduled, _): "Upcoming, not counted yet"
        case (_, .cardRepayment): "Card bill, not spending"
        case (_, .ownTransfer): "Own transfer, not spending"
        case (_, .income): "Money in"
        case (_, .unresolved): "Spending or transfer?"
        case (.provisional, .refund): "Refund on its way"
        case (.provisional, _): "Awaiting, not counted yet"
        case (_, .refund): "Refund"
        case (.posted, _): "On your statement"
        case (.confirmed, _): "Counted"
        }
    }
}
