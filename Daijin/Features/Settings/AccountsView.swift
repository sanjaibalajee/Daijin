import DaijinCore
import SwiftUI

struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Account?

    var body: some View {
        Page {
            let active = model.accounts.filter { !$0.isArchived }
            let archived = model.accounts.filter(\.isArchived)
            ForEach(active) { row($0) }
            if !archived.isEmpty {
                Section {
                    ForEach(archived) { row($0) }
                } header: {
                    Text("Archived").font(TextRole.sub.font).textCase(nil)
                }
            }
        }
        .navigationTitle(model.isDemo ? "Sample accounts" : "Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add account", systemImage: "plus") {
                    editing = Account(name: "", kind: .creditCard, createdAt: .now)
                }
                .accessibilityIdentifier("add-account")
            }
        }
        .sheet(item: $editing) { account in
            AccountEditor(account: account, isNew: !model.accounts.contains { $0.id == account.id })
        }
    }

    private func row(_ account: Account) -> some View {
        Button { editing = account } label: {
            HStack(spacing: Space.medium) {
                IconSlot { AccountDot(account: account) }
                Text(account.fullName).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
    }
}
