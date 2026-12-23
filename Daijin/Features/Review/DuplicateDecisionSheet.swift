import DaijinCore
import SwiftUI

/// Shows two similar records side by side and lets the user settle them.
struct DuplicateDecisionSheet: View {
    var pair: ReviewItem.DuplicatePair
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page {
                record(pair.kept)
                record(pair.other)
                Gap()
                Button("Same purchase", systemImage: "arrow.triangle.merge") {
                    decide("Merged into one purchase") { try await $0.mergeDuplicate(pair.link.id).undo }
                }
                .accessibilityIdentifier("merge")
                Button("Two separate purchases", systemImage: "square.on.square") {
                    decide("Kept as two purchases") { try await $0.keepBoth(pair.link.id).undo }
                }
            }
            .navigationTitle("Same purchase?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
        }
        .presentsProblems()
    }

    private func record(_ row: EntryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            EntryRowView(row: row)
            Text("\(row.sources.map(\.title).formatted(.list(type: .and))), \(row.entry.occurredAt.stamp)")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryInk)
            Text(row.account.fullName)
                .font(.subheadline)
                .foregroundStyle(Color.secondaryInk)
        }
        .padding(.vertical, Space.small)
    }

    private func decide(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        Task {
            if await model.perform(message, { try await change($0) }) { dismiss() }
        }
    }
}
