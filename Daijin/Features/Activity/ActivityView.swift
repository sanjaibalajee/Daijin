import DaijinCore
import SwiftUI

/// Every payment, newest first, with search and filters. Older ones come as they are
/// scrolled to. Opens from "Latest" on Money.
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = LedgerFilter.everything
    @State private var summary: ActivitySummary?
    @State private var categorizing: EntryRow?
    /// How many stretches of time are on screen. A change reads as many again.
    @State private var pages = 1
    /// The filter `summary` was read with.
    @State private var shown: LedgerFilter?

    private struct MoreKey: Hashable {
        var end: Date
        var revision: Int
    }

    private struct LoadKey: Equatable {
        var filter: LedgerFilter
        var revision: Int
    }

    var body: some View {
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
                if let end = summary.continuesBefore {
                    ProgressView()
                        .id(end)
                        .frame(maxWidth: .infinity, minHeight: Row.height)
                        .task(id: MoreKey(end: end, revision: model.revision)) { await loadMore() }
                }
            }
        }
        .overlay { emptyState }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter.searchText, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ActivityFilterMenu(filter: $filter) }
            ToolbarItem(placement: .topBarTrailing) { AddEntryButton() }
        }
        .ledgerBottomBar()
        .task(id: LoadKey(filter: filter, revision: model.revision)) { await load() }
        .onChange(of: filter) { pages = 1 }
        .sheet(item: $categorizing) { row in
            CategoryDecisionSheet(rows: [row], suggestion: row.category?.id)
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
                AmountText(money: day.total.confirmed, isWhole: true)
                    .fixedSize()
                    .accessibilityLabel("\(day.total.confirmed.formatted()) spent")
            }
        }
        .type(.sub)
        .textCase(nil)
    }

    private func filteredTotal(_ summary: ActivitySummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AmountText(money: summary.total.confirmed).type(.display)
            if !summary.total.awaiting.isZero {
                Text("\(summary.total.awaiting.formatted()) not counted yet")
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
                    CatNote("No payments yet", .receipt).type(.body)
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
            let loaded = try await read(from: store)
            guard !Task.isCancelled else { return }
            // Rows the user just changed fade over. Another filter is another list.
            let isSameList = shown == filter
            shown = filter
            withAnimation(isSameList && summary != nil ? Motion.fade : nil) { summary = loaded }
        } catch is CancellationError {
            return
        } catch {
            model.problem = "Activity couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// As many stretches as were on screen, so that a change moves nothing.
    private func read(from store: LedgerStore) async throws -> ActivitySummary {
        var all = try await store.activityPage(matching: filter, calendar: model.calendar)
        for _ in 1..<max(pages, 1) {
            guard let end = all.continuesBefore else { break }
            let next = try await store.activityPage(matching: filter, before: end, calendar: model.calendar)
            all.days += next.days
            all.continuesBefore = next.continuesBefore
        }
        return all
    }

    private func loadMore() async {
        guard let end = summary?.continuesBefore, let store = model.store else { return }
        let filter = filter, revision = model.revision
        do {
            let next = try await store.activityPage(matching: filter, before: end, calendar: model.calendar)
            // Something changed meanwhile, and all of it is being read again.
            guard !Task.isCancelled, self.filter == filter, model.revision == revision, summary?.continuesBefore == end else { return }
            pages += 1
            summary?.days += next.days
            summary?.continuesBefore = next.continuesBefore
        } catch is CancellationError {
            return
        } catch {
            model.report(error)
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
