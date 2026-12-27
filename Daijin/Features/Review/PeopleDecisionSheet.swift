import DaijinCore
import SwiftUI

/// All payments to people in one list. The user takes out what doesn't belong and
/// answers for the rest at once.
struct PeopleDecisionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var leftOut: Set<LedgerEntry.ID> = []
    @State private var categoryID: SpendingCategory.ID?
    /// `nil` until the user says otherwise: on where someone was paid more than once.
    @State private var remembers: Bool?
    /// Payments whose payee has a name to remember.
    @State private var named: Set<LedgerEntry.ID> = []

    var body: some View {
        NavigationStack {
            Page {
                Button(chosen.isEmpty ? "Choose all" : "Choose none") { leftOut = chosen.isEmpty ? [] : Set(rows.map(\.id)) }
                    .accessibilityIdentifier("choose-all")
                ForEach(rows) { choice($0) }
                // Held at the bottom, large text would leave no room for the list.
                if typeSize.isAccessibilitySize { answers }
            }
            .navigationTitle("What were these?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
            .bottomAction {
                if !typeSize.isAccessibilitySize { VStack(spacing: Space.small) { answers } }
            }
            .task(id: rows.map(\.id)) { await lookUpNames() }
            .onChange(of: rows.isEmpty) { _, isEmpty in if isEmpty { flow.answered(or: dismiss) } }
        }
        .lockedByMoney()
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
        if canRemember {
            Toggle("Always for them", isOn: Binding { isAlways } set: { remembers = $0 })
                .tint(Tint.leaf.color)
                .frame(minHeight: Row.target)
                .accessibilityIdentifier("people-always")
        }
        WideButton("Count \(chosen.count) as spending") { settle(asSpending: true) }
            .disabled(chosen.isEmpty || categoryID == nil)
            .accessibilityIdentifier("people-spending")
        QuietButton("Moved between my accounts") { settle(asSpending: false) }
            .disabled(chosen.isEmpty)
            .accessibilityIdentifier("people-transfers")
    }

    private func choice(_ row: EntryRow) -> some View {
        let isChosen = !leftOut.contains(row.id)
        return Button { leftOut.formSymmetricDifference([row.id]) } label: {
            HStack(spacing: Space.medium) {
                IconSlot { Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").imageScale(.large) }
                    .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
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

    /// Only where everyone has a name, and nobody's other payment was taken out.
    private var canRemember: Bool {
        let out = Set(rows.filter { leftOut.contains($0.id) }.map(\.entry.merchantKey))
        return !chosen.isEmpty && rows.filter { chosen.contains($0.id) }.allSatisfy { named.contains($0.id) && !out.contains($0.entry.merchantKey) }
    }

    private var isAlways: Bool {
        let names = rows.filter { chosen.contains($0.id) }.map(\.entry.merchantKey)
        return remembers ?? (Set(names).count < names.count)
    }

    private func lookUpNames() async {
        guard let store = model.store else { return }
        for row in rows where !named.contains(row.id) {
            if (try? await store.payee(of: row.id)) != nil { named.insert(row.id) }
        }
    }

    private func settle(asSpending isSpending: Bool) {
        // Exactly what is on screen, not what may have arrived since.
        let ids = chosen, categoryID = categoryID
        let isAlways = canRemember && isAlways
        let answer: PayeeAnswer? = !isSpending ? .ownTransfer : categoryID.map { PayeeAnswer.spending($0) }
        let name = ids.count == 1 ? "1 payment" : "\(ids.count) payments"
        Task {
            let done = await model.perform(isSpending ? "\(name) counted" : "\(name) between your accounts") {
                if isAlways, let answer { return try await $0.alwaysSettle(ids, as: answer) }
                return try await $0.settle(ids, asSpending: isSpending, categoryID: categoryID)
            }
            // The rest is a new question.
            if done { leftOut = []; self.categoryID = nil }
        }
    }
}
