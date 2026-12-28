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

            Picker("Paid with", selection: way) {
                Text("Any way").tag(Way?.none)
                ForEach(Way.all, id: \.self) { way in
                    Text(way.method.title(on: way.kind ?? .bank)).tag(Way?.some(way))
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

    /// "Card" alone would mix credit and debit cards.
    private struct Way: Hashable {
        var method: LedgerEntry.PaymentMethod
        var kind: Account.Kind?

        static let all = [
            Way(method: .card, kind: .creditCard), Way(method: .card, kind: .bank),
            Way(method: .upi), Way(method: .applePay), Way(method: .cash), Way(method: .bankTransfer),
        ]
    }

    private var way: Binding<Way?> {
        Binding {
            filter.paymentMethod.map { Way(method: $0, kind: filter.accountKind) }
        } set: { way in
            filter.paymentMethod = way?.method
            filter.accountKind = way?.kind
        }
    }

    private var isActive: Bool {
        filter.category != nil || filter.accountID != nil || filter.paymentMethod != nil
    }
}
