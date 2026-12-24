import DaijinCore
import SwiftUI

/// All payments to people in one list. The user takes out what doesn't belong and
/// answers for the rest at once.
struct PeopleDecisionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var leftOut: Set<LedgerEntry.ID> = []
    @State private var categoryID: SpendingCategory.ID?
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        NavigationStack {
            Page {
                Button(chosen.isEmpty ? "Choose all" : "Choose none") { leftOut = chosen.isEmpty ? [] : Set(rows.map(\.id)) }
                    .accessibilityIdentifier("choose-all")
                ForEach(rows) { choice($0) }
                // Held at the bottom, large text would leave no room for the list.
                if typeSize.isAccessibilitySize { answers }
            }
            .navigationTitle("Spending or transfers?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .bottomAction {
                if !typeSize.isAccessibilitySize { VStack(spacing: Space.small) { answers } }
            }
            .onChange(of: rows.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
        }
        .presentsProblems()
    }

    @ViewBuilder private var answers: some View {
        Menu {
            Picker("Category", selection: $categoryID) {
                ForEach(model.categories) { Label($0.name, systemImage: $0.outline).tag(SpendingCategory.ID?.some($0.id)) }
            }
            .pickerStyle(.inline)
        } label: {
            let category = model.categories.first { $0.id == categoryID }
            FigureRow(name: "Category", figure: category?.name ?? "Choose", symbol: "chevron.up.chevron.down")
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("people-category")
        WideButton("Count \(chosen.count) as spending") { settle(asSpending: true) }
            .disabled(chosen.isEmpty || categoryID == nil)
            .accessibilityIdentifier("people-spending")
        QuietButton(chosen.count == 1 ? "My own transfer" : "My own transfers") { settle(asSpending: false) }
            .disabled(chosen.isEmpty)
            .accessibilityIdentifier("people-transfers")
    }

    private func choice(_ row: EntryRow) -> some View {
        let isChosen = !leftOut.contains(row.id)
        return Button { leftOut.formSymmetricDifference([row.id]) } label: {
            HStack(spacing: Space.medium) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large)
                    .frame(width: iconWidth)
                    .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                    .accessibilityHidden(true)
                EntryRowView(row: row, showsDate: true, showsIcon: false)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("person-row")
    }

    /// Follows the ledger: what is answered leaves the list.
    private var rows: [EntryRow] { model.reviewItems.unidentifiedPayments }
    private var chosen: [LedgerEntry.ID] { rows.map(\.id).filter { !leftOut.contains($0) } }

    private func settle(asSpending isSpending: Bool) {
        // Exactly what is on screen, not what may have arrived since.
        let ids = chosen, categoryID = categoryID
        let name = ids.count == 1 ? "1 payment" : "\(ids.count) payments"
        Task {
            let done = await model.perform(isSpending ? "\(name) counted" : "\(name) marked as your own") {
                try await $0.settle(ids, asSpending: isSpending, categoryID: categoryID)
            }
            // The rest is a new question.
            if done { leftOut = []; self.categoryID = nil }
        }
    }
}
