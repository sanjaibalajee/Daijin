import DaijinCore
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = LedgerFilter.everything
    @State private var summary: ActivitySummary?
    @State private var categorizing: EntryRow?

    private struct LoadKey: Equatable {
        var filter: LedgerFilter
        var revision: Int
    }

    var body: some View {
        NavigationStack {
            Page {
                if let summary, !summary.isEmpty {
                    if filter != .everything { filteredTotal(summary) }
                    ForEach(summary.days) { day in
                        Section {
                            ForEach(day.rows) { row in entryLink(row) }
                        } header: {
                            dayHeader(day)
                        }
                    }
                }
            }
            .overlay { emptyState }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .marksSample(model.isDemo)
            .searchable(text: $filter.searchText, prompt: "Search")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ActivityFilterMenu(filter: $filter) }
            }
            .ledgerBottomBar()
            .ledgerDestinations()
            .task(id: LoadKey(filter: filter, revision: model.revision)) { await load() }
            .sheet(item: $categorizing) { row in
                CategoryDecisionSheet(rows: [row], suggestion: row.category?.id)
            }
        }
    }

    private func entryLink(_ row: EntryRow) -> some View {
        NavigationLink(value: LedgerRoute.entry(row.id)) { EntryRowView(row: row) }
            .navigationLinkIndicatorVisibility(.hidden)
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(row) }.tint(.red)
            }
            .swipeActions(edge: .leading) {
                if row.entry.kind.isCategorizable {
                    Button("Category", systemImage: "tag") { categorizing = row }
                        .tint(.gray)
                }
            }
    }

    private func dayHeader(_ day: ActivityDay) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title(for: day.date))
            Spacer()
            // An upcoming payment hasn't spent anything, not even zero.
            if day.date <= model.now {
                AmountText(money: day.total.confirmed)
                    .fixedSize()
                    .accessibilityLabel("\(day.total.confirmed.formatted()) spent")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.secondaryInk)
        .textCase(nil)
    }

    private func filteredTotal(_ summary: ActivitySummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AmountText(money: summary.total.confirmed).font(.title.weight(.semibold))
            if !summary.total.awaiting.isZero {
                Text("\(summary.total.awaiting.formatted()) awaiting")
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var emptyState: some View {
        if let summary, summary.isEmpty {
            if !filter.searchText.isEmpty {
                ContentUnavailableView.search(text: filter.searchText)
            } else if filter != .everything {
                ContentUnavailableView {
                    Label("No matches", systemImage: "line.3.horizontal.decrease.circle")
                } actions: {
                    Button("Clear filters") { filter = .everything }
                }
            } else {
                ContentUnavailableView {
                    CatView(pose: .sit).frame(width: 132)
                    Text("No entries yet").font(.body).foregroundStyle(Color.secondaryInk)
                }
            }
        }
    }

    private func title(for date: Date) -> String {
        let calendar = model.calendar
        let today = calendar.startOfDay(for: model.now)
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        switch calendar.dateComponents([.day], from: date, to: today).day {
        case 0?: return "Today"
        case 1?: return "Yesterday"
        default: return day
        }
    }

    private func load() async {
        if summary != nil, !filter.searchText.isEmpty {
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !Task.isCancelled, let store = model.store else { return }
        do {
            let loaded = try await store.activity(matching: filter, calendar: model.calendar)
            guard !Task.isCancelled else { return }
            withAnimation(summary == nil ? nil : .default) { summary = loaded }
        } catch is CancellationError {
            return
        } catch {
            model.problem = "Activity couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    private func delete(_ row: EntryRow) {
        Task {
            await model.perform("Deleted \(row.entry.merchantName)") { store in
                try await store.delete(row.id).undo
            }
        }
    }
}
