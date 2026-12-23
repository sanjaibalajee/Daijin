import DaijinCore
import SwiftUI

/// Payments read from alerts whose format hasn't been proven yet. The user
/// compares them with what they remember, fixes or removes any, and agrees.
struct AlertsDecisionSheet: View {
    var group: ReviewItem.AlertGroup
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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
                            Button("Delete", role: .destructive) { delete(row) }
                        }
                }
            }
            .navigationTitle("Read correctly?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .bottomAction {
                WideButton(rows.count == 1 ? "Looks right" : "All \(rows.count) look right", action: accept)
                    .accessibilityIdentifier("accept-alerts")
            }
            .sheet(item: $editing) { EntryEditor(mode: .edit($0)) }
            .onChange(of: rows.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
        }
        .presentsProblems()
    }

    /// Follows the ledger, since rows can be edited or deleted from here.
    private var rows: [EntryRow] {
        for case .alertsToCheck(let current) in model.reviewItems
        where current.parserVersion == group.parserVersion && current.atStake.currencyCode == group.atStake.currencyCode {
            return current.rows
        }
        return []
    }

    private func accept() {
        // Exactly what is on screen, not what may have arrived since.
        let ids = rows.map(\.id)
        Task { await model.perform(ids.count == 1 ? "1 payment confirmed" : "\(ids.count) payments confirmed") { try await $0.acceptAlerts(ids) } }
    }

    private func delete(_ row: EntryRow) {
        let id = row.id
        Task { await model.perform("Deleted") { try await $0.delete(id).undo } }
    }
}
