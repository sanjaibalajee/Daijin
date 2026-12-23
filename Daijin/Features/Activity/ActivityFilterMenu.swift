import DaijinCore
import SwiftUI

struct ActivityFilterMenu: View {
    @Binding var filter: LedgerFilter
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Picker("Category", selection: $filter.category) {
                Text("All categories").tag(LedgerFilter.CategoryMatch?.none)
                Label("Needs a category", systemImage: "circle.dashed")
                    .tag(LedgerFilter.CategoryMatch?.some(.uncategorized))
                ForEach(model.categories) { category in
                    Label(category.name, systemImage: category.outline)
                        .tag(LedgerFilter.CategoryMatch?.some(.category(category.id)))
                }
            }
            .pickerStyle(.menu)

            Picker("Account", selection: $filter.accountID) {
                Text("All accounts").tag(Account.ID?.none)
                ForEach(model.accounts) { account in
                    Label(account.name, systemImage: account.symbol).tag(Account.ID?.some(account.id))
                }
            }
            .pickerStyle(.menu)

            Picker("Paid with", selection: $filter.paymentMethod) {
                Text("Any way").tag(LedgerEntry.PaymentMethod?.none)
                ForEach(LedgerEntry.PaymentMethod.allCases, id: \.self) { method in
                    Text(method.title).tag(LedgerEntry.PaymentMethod?.some(method))
                }
            }
            .pickerStyle(.menu)

            if isActive {
                Button("Clear filters", systemImage: "xmark", role: .destructive) {
                    filter = LedgerFilter(searchText: filter.searchText)
                }
            }
        } label: {
            Label("Filter", systemImage: "line.3.horizontal.decrease")
                .symbolVariant(isActive ? .circle.fill : .none)
        }
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityIdentifier("filter")
    }

    private var isActive: Bool {
        filter.category != nil || filter.accountID != nil || filter.paymentMethod != nil
    }
}
