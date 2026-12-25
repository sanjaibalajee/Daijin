import DaijinCore
import SwiftUI

struct MerchantMemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var rules: [MerchantRule]?

    var body: some View {
        Page {
            ForEach(rules ?? []) { rule in
                FigureRow(name: rule.merchantName, figure: categoryName(rule))
                    .accessibilityElement(children: .combine)
                    .swipeActions {
                        Button("Forget", role: .destructive) { forget(rule) }.tint(.red)
                    }
                    .contextMenu {
                        Button("Forget", systemImage: "trash", role: .destructive) { forget(rule) }
                    }
            }
        }
        .overlay {
            if rules?.isEmpty == true {
                Text("Nothing remembered yet").foregroundStyle(Color.secondaryInk)
            }
        }
        .navigationTitle("Remembered merchants")
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar(showsAdd: false)
        .task(id: model.revision) { await load() }
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            rules = try await store.merchantRules()
        } catch {
            model.problem = "Remembered merchants couldn’t be loaded. Go back and try again."
        }
    }

    private func categoryName(_ rule: MerchantRule) -> String {
        model.categories.first { $0.id == rule.categoryID }?.name ?? ""
    }

    private func forget(_ rule: MerchantRule) {
        Task {
            await model.perform("Forgot \(rule.merchantName)") { store in
                try await store.forgetMerchant(rule.merchantKey)
            }
        }
    }
}
