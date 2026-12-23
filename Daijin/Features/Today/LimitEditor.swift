import DaijinCore
import SwiftUI

struct LimitEditor: View {
    var status: WeeklyLimitStatus?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Page {
                AmountField(text: $amountText, isFocused: $isFocused)
                if let status {
                    FigureRow(name: "Spent", figure: status.spent.confirmed.formatted())
                    if !status.spent.awaiting.isZero {
                        FigureRow(name: "Awaiting", figure: status.spent.awaiting.formatted())
                    }
                    if !status.undecided.isZero {
                        FigureRow(name: "In Review, not counted", figure: status.undecided.formatted())
                    }
                }
                Text(flexibleNames).foregroundStyle(Color.secondaryInk)
                if status != nil {
                    Button("Remove limit", role: .destructive) { save(nil) }.foregroundStyle(.red)
                }
            }
            .navigationTitle("Weekly limit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(AmountInput.typed(amountText)) }
                        .disabled(AmountInput.typed(amountText) == nil)
                }
            }
            .onAppear {
                if let status { amountText = AmountInput.fieldText(for: status.limit) }
                isFocused = true
            }
        }
        .presentsProblems()
        .presentationDetents([.medium, .large])
    }

    /// What the limit covers. Purchases without a category count until sorted.
    private var flexibleNames: String {
        let names = model.categories.filter(\.isFlexible).map(\.name) + ["Unsorted"]
        return names.formatted(.list(type: .and, width: .narrow))
    }

    private func save(_ limit: Money?) {
        Task {
            let message = limit == nil ? "Weekly limit removed" : "Weekly limit saved"
            let saved = await model.perform(message) { store in
                try await store.setWeeklyLimit(limit)
                return nil
            }
            if saved { dismiss() }
        }
    }
}
