import DaijinCore
import SwiftUI

/// Payments Daijin can't vouch for by itself: read from a format that hasn't been
/// proven yet, or tapped without any word from the bank. The user compares them
/// with what they remember, fixes or removes any, and agrees.
struct AlertsDecisionSheet: View {
    var item: ReviewItem
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @State private var editing: EntryRow?

    var body: some View {
        NavigationStack {
            Page {
                ForEach(rows) { row in
                    Button { editing = row } label: { EntryRowView(row: row, showsDate: true) }
                        .foregroundStyle(.primary)
                        .accessibilityHint("Edits it")
                        .accessibilityIdentifier("alert-row")
                        .swipeActions {
                            Button("Delete", role: .destructive) { delete(row) }.tint(.red)
                            corrections(row).tint(.gray)
                        }
                        .contextMenu { corrections(row) }
                        .accessibilityActions { corrections(row) }
                }
            }
            .navigationTitle(areTaps ? "Did these go through?" : "Read correctly?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
            .bottomAction {
                WideButton(agreement, action: accept)
                    .accessibilityIdentifier("accept-alerts")
            }
            .sheet(item: $editing) { EntryEditor(mode: .edit($0)) }
            .onChange(of: rows.isEmpty) { _, isEmpty in if isEmpty { flow.answered(or: dismiss) } }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private var areTaps: Bool { if case .unmatchedTaps = item { true } else { false } }

    private var agreement: String {
        switch (areTaps, rows.count) {
        case (false, 1): "Looks right"
        case (false, let count): "All \(count) look right"
        case (true, 1): "Yes, count it"
        case (true, let count): "Yes, count all \(count)"
        }
    }

    /// Follows the ledger, since rows can be edited or deleted from here.
    private var rows: [EntryRow] {
        switch model.reviewItems.first(where: { $0.id == item.id }) {
        case .alertsToCheck(let group): group.rows
        case .unmatchedTaps(let group): group.rows
        default: []
        }
    }

    /// What the editor can't change: whether money paid a card, came back from a
    /// shop or was spent.
    @ViewBuilder
    private func corrections(_ row: EntryRow) -> some View {
        switch row.entry.kind {
        case .refund where row.canBecome(.cardRepayment):
            Button("Card bill", systemImage: "creditcard") { correct(row) { try await $0.markAsCardBill($1) } }
        case .income:
            if row.canBecome(.ownTransfer) {
                Button("Between my accounts", systemImage: "arrow.left.arrow.right") { correct(row) { try await $0.markAsOwnTransfer($1) } }
            }
            if row.canBecome(.refund) {
                Button("Refund", systemImage: "arrow.uturn.backward") { correct(row) { try await $0.markAsRefund($1) } }
            }
        case .ownTransfer where row.canBecome(.income), .refund where row.canBecome(.income):
            Button("Money in", systemImage: "arrow.down.left") { correct(row) { try await $0.markAsMoneyIn($1) } }
        case .cardRepayment where row.canBecome(.refund):
            Button("Refund", systemImage: "arrow.uturn.backward") { correct(row) { try await $0.markAsRefund($1) } }
        case .cardRepayment where row.canBecome(.purchase):
            Button("Spending", systemImage: "bag") { correct(row) { try await $0.markAsSpending($1, categoryID: nil) } }
        default: EmptyView()
        }
    }

    private func correct(_ row: EntryRow, _ change: @escaping @Sendable (LedgerStore, LedgerEntry.ID) async throws -> LedgerChange) {
        let id = row.id
        Task { await model.perform("Changed") { try await change($0, id).undo } }
    }

    private func accept() {
        // Exactly what is on screen, not what may have arrived since.
        let ids = rows.map(\.id)
        let areTaps = areTaps
        Task {
            let done = areTaps ? "confirmed" : "checked"
            await model.perform(ids.count == 1 ? "1 payment \(done)" : "\(ids.count) payments \(done)") {
                areTaps ? try await $0.confirm(ids) : try await $0.acceptAlerts(ids)
            }
        }
    }

    private func delete(_ row: EntryRow) {
        let id = row.id
        Task { await model.perform("Deleted") { try await $0.delete(id).undo } }
    }
}
