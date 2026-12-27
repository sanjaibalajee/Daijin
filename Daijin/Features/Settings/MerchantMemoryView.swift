import DaijinCore
import SwiftUI

/// What Daijin files by itself since the user said so once: shops by their category,
/// and people by what they are paid for.
struct MerchantMemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var rules: [MerchantRule]?
    @State private var payees: [PayeeRule] = []

    var body: some View {
        Page {
            ForEach(rules ?? []) { rule in
                row(rule.merchantName, categoryID: rule.categoryID) { try await $0.forgetMerchant(rule.merchantKey) }
            }
            if !payees.isEmpty {
                Section {
                    ForEach(payees, id: \.payeeKey) { rule in
                        row(rule.payeeName, categoryID: rule.categoryID) { try await $0.forgetPayee(rule.payeeKey) }
                    }
                } header: {
                    Text("People").type(.sub).textCase(nil)
                }
            }
        }
        .overlay {
            if rules?.isEmpty == true, payees.isEmpty {
                CatNote("Choose “Always” for a shop or a person, and it is kept here.", .magnifier)
            }
        }
        .navigationTitle("Remembered shops")
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) { await load() }
    }

    /// - Parameter categoryID: `nil` for a person who only holds the user's own money.
    private func row(
        _ name: String, categoryID: SpendingCategory.ID?, forget: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo
    ) -> some View {
        let category = model.categories.first { $0.id == categoryID }
        return HStack(spacing: Space.medium) {
            IconSlot(category?.outline ?? "arrow.left.arrow.right", tint: category?.tint ?? .sea)
            FigureRow(name: name, figure: category?.name ?? "Between my accounts")
            Button("Forget \(name)", systemImage: "xmark") {
                Task { await model.perform("Forgot \(name)") { try await forget($0) } }
            }
            .labelStyle(.iconOnly)
            .imageScale(.small)
            .foregroundStyle(Color.secondaryInk)
            .buttonStyle(.plain)
            .frame(minWidth: Row.target, minHeight: Row.target)
            .contentShape(.rect)
        }
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            payees = try await store.payeeRules()
            rules = try await store.merchantRules()
        } catch {
            model.problem = "What Daijin remembers couldn’t be loaded. Go back and try again."
        }
    }
}
