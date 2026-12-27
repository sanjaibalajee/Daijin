import DaijinCore
import SwiftUI

/// Settles what a payment to a person was, once or always for them. A tap on a
/// category is the answer.
struct PaymentDecisionSheet: View {
    var row: EntryRow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    /// `nil` when nothing names them well enough to remember.
    @State private var payee: Payee?
    @State private var isAlways = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Page {
                EntryRowView(row: row, showsDate: true)
                CategoryGrid(selection: answer)
                    .padding(.vertical, Space.small)
                if let payee {
                    Toggle(isOn: $isAlways) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Always for \(payee.name)")
                            if isAlways, !payee.waiting.isEmpty {
                                Text(payee.waiting.count == 1 ? "1 more is answered with it" : "\(payee.waiting.count) more are answered with it").type(.sub)
                            }
                        }
                    }
                    .tint(Tint.leaf.color)
                    .accessibilityIdentifier("always-payee")
                }
            }
            .navigationTitle("What was this for?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
            .bottomAction {
                Button { decide(nil) } label: {
                    Label("Moved between my accounts", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.quietCapsule(.sea))
                .disabled(isSaving)
                .accessibilityIdentifier("own-transfer")
            }
            .task { await lookUp() }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private var answer: Binding<SpendingCategory.ID?> { Binding { nil } set: { if let id = $0 { decide(id) } } }

    /// Someone paid before is most likely paid for the same thing again.
    private func lookUp() async {
        guard let store = model.store else { return }
        payee = try? await store.payee(of: row.id)
        isAlways = payee.map { $0.otherPayments > 0 } ?? false
    }

    /// - Parameter categoryID: What it was spent on. `nil` when it wasn't spent at all.
    private func decide(_ categoryID: SpendingCategory.ID?) {
        guard !isSaving else { return }
        isSaving = true
        let id = row.id, isAlways = isAlways && payee != nil, name = row.entry.merchantName
        let category = model.categories.first { $0.id == categoryID }?.name
        let what = category ?? "between your accounts"
        Task {
            let saved = await model.perform(isAlways ? "Always \(what) for \(name) now" : "\(name) is \(what)") { store in
                if isAlways { return try await store.alwaysSettle([id], as: categoryID.map { PayeeAnswer.spending($0) } ?? .ownTransfer) }
                return if let categoryID {
                    try await store.markAsSpending(id, categoryID: categoryID).undo
                } else {
                    try await store.markAsOwnTransfer(id).undo
                }
            }
            isSaving = false
            if saved { flow.answered(or: dismiss) }
        }
    }
}
