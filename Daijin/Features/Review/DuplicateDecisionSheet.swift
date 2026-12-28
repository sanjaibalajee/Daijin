import DaijinCore
import SwiftUI

/// Shows two similar records side by side and lets the user settle them.
struct DuplicateDecisionSheet: View {
    var pair: ReviewItem.DuplicatePair
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                record(pair.kept)
                record(pair.other)
                Gap()
                Group {
                    Button("Same purchase", systemImage: "arrow.triangle.merge") {
                        decide("Merged into one purchase") { try await $0.mergeDuplicate(pair.link.id).undo }
                    }
                    .accessibilityIdentifier("merge")
                    Button("Two separate purchases", systemImage: "square.on.square") {
                        decide("Kept as two purchases") { try await $0.keepBoth(pair.link.id).undo }
                    }
                }
                .frame(minHeight: Row.height)
            }
            .navigationTitle("Same purchase?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private func record(_ row: EntryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            EntryRowView(row: row, hasCaption: true)
            HStack(alignment: .top, spacing: Space.medium) {
                // Under the name, not under the icon.
                IconSlot { Color.clear.frame(height: 1) }
                VStack(alignment: .leading, spacing: Space.half) {
                    Text("\(row.sources.map(\.title).formatted(.list(type: .and))), \(row.when)")
                    Text(row.account.fullName)
                }
                .type(.sub)
            }
        }
        .padding(.vertical, Space.row)
    }

    private func decide(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        Task {
            if await model.perform(message, { try await change($0) }) { flow.answered(or: dismiss) }
        }
    }
}
