import DaijinCore
import SwiftUI

/// One amount for everything spent in a month. The number is always the user's:
/// what earlier months came to is shown and never filled in.
struct BudgetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var current: Money?
    @State private var earlier: [PeriodFlow] = []
    @State private var hasLoaded = false
    @FocusState private var isFocused: Bool

    private var month: SpendingPeriod { SpendingPeriod(.month, containing: model.now, calendar: model.calendar) }

    var body: some View {
        NavigationStack {
            Page {
                AmountField(text: $amountText, isFocused: $isFocused)
                ForEach(earlier.reversed()) { item in
                    NavigationLink(value: LedgerRoute.evidence(.spent(item.period.title, LedgerFilter(interval: item.period.interval)))) {
                        FigureRow(name: item.isPartial ? "\(item.period.title), partly" : item.period.title, figure: item.flow.spent.figure)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("earlier-month")
                }
                if current != nil {
                    Button("Remove budget", role: .destructive) { save(nil) }.foregroundStyle(.red)
                }
            }
            .navigationTitle("Monthly budget")
            .navigationBarTitleDisplayMode(.inline)
            .ledgerDestinations()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(AmountInput.typed(amountText)) }
                        .disabled(AmountInput.typed(amountText) == nil)
                        .accessibilityIdentifier("save-budget")
                }
            }
            .task { await load() }
        }
        .lockedByMoney()
        .presentsProblems()
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        guard let store = model.store, !hasLoaded else { return }
        do {
            current = try await store.monthlyBudget(for: month, calendar: model.calendar)
            earlier = try await store.history(through: month.previous(model.calendar), count: 3, calendar: model.calendar)
            if let current, amountText.isEmpty { amountText = AmountInput.fieldText(for: current) }
            hasLoaded = true
            isFocused = true
        } catch {
            model.report(error)
        }
    }

    private func save(_ amount: Money?) {
        Task {
            let month = month, calendar = model.calendar
            let saved = await model.perform(amount == nil ? "Budget removed" : "Budget saved") { store in
                try await store.setMonthlyBudget(amount, from: month, calendar: calendar)
                return nil
            }
            if saved { dismiss() }
        }
    }
}
