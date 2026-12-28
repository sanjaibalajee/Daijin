import DaijinCore
import SwiftUI

/// Settles whether a payment to a person was spending.
struct PaymentDecisionSheet: View {
    var row: EntryRow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var categoryID: SpendingCategory.ID?

    var body: some View {
        NavigationStack {
            Page {
                EntryRowView(row: row, showsDate: true)
                CategoryGrid(selection: $categoryID)
                    .padding(.vertical, Space.small)
            }
            .navigationTitle("Spending or transfer?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .bottomAction {
                VStack(spacing: Space.small) {
                    Button {
                        let categoryID = categoryID
                        decide("Counted as spending") { try await $0.markAsSpending(row.id, categoryID: categoryID).undo }
                    } label: {
                        Text("Count as spending")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, minHeight: Row.target)
                    }
                    .prominentAction()
                    .buttonBorderShape(.capsule)
                    .disabled(categoryID == nil)
                    Button {
                        decide("Marked as your own transfer") { try await $0.markAsOwnTransfer(row.id).undo }
                    } label: {
                        Text("My own transfer").frame(maxWidth: .infinity, minHeight: Row.target)
                    }
                    .accessibilityIdentifier("own-transfer")
                }
            }
        }
        .presentsProblems()
    }

    private func decide(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        Task {
            if await model.perform(message, { try await change($0) }) { dismiss() }
        }
    }
}
