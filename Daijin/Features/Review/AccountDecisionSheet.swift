import DaijinCore
import SwiftUI

/// Payments from a card Daijin hasn't seen. They enter the ledger once the user
/// says which account it is.
struct AccountDecisionSheet: View {
    var group: ReviewItem.HeldGroup
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var accountID: Account.ID?
    @State private var adding: Account?
    @State private var isDiscarding = false
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        NavigationStack {
            Page {
                ForEach(model.spendingAccounts.filter { $0.kind != .cash }) { account in
                    Button { accountID = account.id } label: {
                        HStack(spacing: Space.medium) {
                            Image(systemName: accountID == account.id ? "checkmark.circle.fill" : "circle")
                                .imageScale(.large)
                                .frame(width: iconWidth)
                                .foregroundStyle(accountID == account.id ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                            Text(account.fullName).multilineTextAlignment(.leading)
                        }
                        .frame(minHeight: 44)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(accountID == account.id ? .isSelected : [])
                }
                Button { adding = .named(by: group.hint) } label: {
                    HStack(spacing: Space.medium) {
                        Image(systemName: "plus").imageScale(.large).frame(width: iconWidth)
                        Text("New account")
                    }
                    .frame(minHeight: 44)
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("new-account")
                Gap()
                ForEach(group.payments, id: \.sourceItemID) { PaymentRow(payment: $0) }
            }
            .navigationTitle(group.hint.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .bottomAction {
                VStack(spacing: Space.small) {
                    WideButton(accountID == nil ? "Choose an account" : group.payments.count == 1 ? "Add 1 payment" : "Add \(group.payments.count) payments", action: add)
                        .disabled(accountID == nil)
                        .accessibilityIdentifier("add-held")
                    QuietButton("Don’t add these") { isDiscarding = true }
                        .confirmationDialog("Leave these out?", isPresented: $isDiscarding, titleVisibility: .visible) {
                            Button("Leave out", role: .destructive, action: discard)
                        } message: {
                            Text("They won’t be imported again.")
                        }
                }
            }
            .sheet(item: $adding) { account in
                AccountEditor(account: account, isNew: true) { accountID = $0 }
            }
        }
        .presentsProblems()
    }

    private func add() {
        guard let accountID else { return }
        let group = group
        finish(group.payments.count == 1 ? "1 payment added" : "\(group.payments.count) payments added") {
            try await $0.bind(group.hint, in: group.sourceScope, of: group.source, to: accountID)
        }
    }

    private func discard() {
        let group = group
        finish("Left out") { try await $0.discardHeld(group.hint, in: group.sourceScope, of: group.source) }
    }

    private func finish(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> Void) {
        Task {
            let saved = await model.perform(message) { store in
                try await change(store)
                return nil
            }
            if saved { dismiss() }
        }
    }
}
