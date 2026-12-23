import DaijinCore
import SwiftUI

extension View {
    func ledgerDestinations() -> some View {
        navigationDestination(for: LedgerRoute.self) { route in
            switch route {
            case .entry(let id): EntryDetailView(entryID: id)
            case .awaiting, .week, .day, .change: SupportingEntriesView(route: route)
            }
        }
    }
}

/// The purchases behind a number on Today.
struct SupportingEntriesView: View {
    private struct Group: Identifiable {
        var id: String { title }
        var title: String
        var total: Money
        var rows: [EntryRow]
    }

    var route: LedgerRoute
    @Environment(AppModel.self) private var model
    @State private var groups: [Group]?

    var body: some View {
        Page {
            ForEach(groups ?? []) { group in
                Section {
                    ForEach(group.rows) { row in
                        NavigationLink(value: LedgerRoute.entry(row.id)) {
                            EntryRowView(row: row, showsDate: true)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                    }
                    if group.rows.isEmpty {
                        Text("None").foregroundStyle(Color.secondaryInk)
                    }
                } header: {
                    HStack {
                        Text(group.title)
                        Spacer()
                        AmountText(money: group.total)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryInk)
                    .textCase(nil)
                }
            }
        }
        .overlay {
            if let groups, groups.allSatisfy(\.rows.isEmpty) {
                Text(emptyText)
                    .foregroundStyle(Color.secondaryInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ground)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar(showsAdd: false)
        .task(id: model.revision) { await load() }
    }

    private var title: String {
        switch route {
        case .awaiting: "Awaiting confirmation"
        case .week: "This week"
        case .day(let interval): interval.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .change(let evidence): evidence.category.name
        case .entry: ""
        }
    }

    private var emptyText: String {
        if case .awaiting = route { return "All confirmed" }
        return "Nothing spent"
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            switch route {
            case .awaiting(let week):
                let rows = try await store.awaitingRows(in: week)
                let total = try await store.spending(matching: LedgerFilter(interval: week)).awaiting
                groups = [Group(title: "Not counted yet", total: total, rows: rows)]
            case .week(let day), .day(let day):
                let filter = LedgerFilter(interval: day)
                let total = try await store.spending(matching: filter)
                var loaded = [Group(title: "Spent", total: total.confirmed, rows: try await store.confirmedRows(matching: filter))]
                let awaiting = try await store.awaitingRows(in: day)
                if !awaiting.isEmpty {
                    loaded.append(Group(title: "Awaiting confirmation", total: total.awaiting, rows: awaiting))
                }
                groups = loaded
            case .change(let evidence):
                groups = [
                    try await group("This week", evidence.category, evidence.current, store),
                    try await group("Last week by now", evidence.category, evidence.previous, store),
                ]
            case .entry:
                groups = []
            }
        } catch {
            model.problem = "These purchases couldn’t be loaded. Go back and try again."
        }
    }

    private func group(
        _ title: String,
        _ category: SpendingCategory,
        _ interval: DateInterval,
        _ store: LedgerStore
    ) async throws -> Group {
        let filter = LedgerFilter(interval: interval, category: .category(category.id))
        return Group(
            title: title,
            total: try await store.spending(matching: filter).confirmed,
            rows: try await store.confirmedRows(matching: filter)
        )
    }
}
