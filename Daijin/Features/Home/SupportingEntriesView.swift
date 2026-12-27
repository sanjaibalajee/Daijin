import DaijinCore
import SwiftUI

extension View {
    /// The pages of Money, wherever they are opened from. All of them stay behind its lock.
    func ledgerDestinations() -> some View {
        navigationDestination(for: LedgerRoute.self) { route in
            Group {
                switch route {
                case .review: ReviewView()
                case .activity: ActivityView()
                case .entry(let id): EntryDetailView(entryID: id)
                case .categories(let period): CategoriesView(period: period)
                case .history(let period): HistoryView(period: period)
                case .merchants(let period): MerchantsView(period: period)
                case .card(let id): CardView(accountID: id)
                case .evidence(let evidence): SupportingEntriesView(evidence: evidence)
                case .more(let period): MoreView(period: period)
                }
            }
            .lockedByMoney()
        }
    }
}

/// The entries behind a number or a claim.
struct SupportingEntriesView: View {
    private struct Loaded: Identifiable {
        var group: Evidence.Group
        var figure: String?
        var rows: [EntryRow]
        /// Known, but not in the ledger yet.
        var payments: [ObservationCandidate] = []
        var drafts: [PaymentDraft] = []
        var id: Evidence.Group { group }

        var isEmpty: Bool { rows.isEmpty && payments.isEmpty && drafts.isEmpty }
    }

    var evidence: Evidence
    @Environment(AppModel.self) private var model
    @State private var groups: [Loaded]?

    var body: some View {
        Page {
            ForEach(groups ?? []) { group in
                Section {
                    ForEach(group.rows) { row in
                        NavigationLink(value: LedgerRoute.entry(row.id)) {
                            EntryRowView(row: row, showsDate: !isOneDay, showsTime: isOneDay)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                    }
                    ForEach(group.payments, id: \.self) { PaymentRow(payment: $0) }
                    ForEach(group.drafts) { draft in
                        FigureRow(
                            name: draft.merchantText.isEmpty ? draft.source.unclearTitle : draft.merchantText,
                            figure: "No amount", icon: draft.source.symbol
                        )
                        .accessibilityElement(children: .combine)
                    }
                    if group.isEmpty {
                        Text("None").foregroundStyle(Color.secondaryInk)
                    }
                } header: {
                    HStack {
                        Text(group.group.title)
                        Spacer()
                        if let figure = group.figure { Text(figure).monospacedDigit() }
                    }
                    .type(.sub)
                    .textCase(nil)
                }
            }
        }
        .fadesIn(once: groups != nil)
        .overlay {
            if let groups, groups.allSatisfy(\.isEmpty) {
                Text(emptyText)
                    .foregroundStyle(Color.secondaryInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ground)
            }
        }
        .navigationTitle(evidence.title)
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) { await load() }
    }

    /// Under a day's own name its date says nothing.
    private var isOneDay: Bool {
        guard case .confirmed(let filter)? = evidence.groups.first?.part, let days = filter.interval else { return false }
        return days.duration <= 90_000
    }

    private var emptyText: String {
        if case .awaiting = evidence.groups.first?.part { return "Everything is counted" }
        return "Nothing here"
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            var loaded: [Loaded] = []
            for group in evidence.groups {
                let part = try await load(group, store)
                // Nothing left to count needs no heading of its own.
                switch group.part {
                case .awaiting, .moneyIn(_, isArriving: true): if part.rows.isEmpty, evidence.groups.count > 1 { continue }
                default: break
                }
                loaded.append(part)
            }
            groups = loaded
        } catch {
            model.report(error, "These purchases couldn’t be loaded. Go back and try again.")
        }
    }

    private func total(_ rows: [EntryRow]) throws -> String { try Money.sum(rows.map(\.entry.amount.magnitude)).formatted() }

    private func load(_ group: Evidence.Group, _ store: LedgerStore) async throws -> Loaded {
        switch group.part {
        case .confirmed(let filter):
            let total = try await store.spending(matching: filter).confirmed
            return Loaded(group: group, figure: total.formatted(), rows: try await store.confirmedRows(matching: filter))
        case .awaiting(let filter):
            let total = try await store.spending(matching: filter).awaiting
            return Loaded(group: group, figure: total.formatted(), rows: try await store.awaitingRows(matching: filter))
        case .inReview(let interval):
            let undecided = try await store.undecidedPayments(in: interval)
            return Loaded(group: group, rows: undecided.rows, payments: undecided.payments, drafts: undecided.drafts)
        case .moneyIn(let interval, let isArriving):
            let rows = try await store.moneyInRows(in: interval).filter { ($0.entry.lifecycle == .provisional) == isArriving }
            return Loaded(group: group, figure: try total(rows), rows: rows)
        case .billPayments(let interval):
            let rows = try await store.billPaymentRows(in: interval)
            return Loaded(group: group, figure: try total(rows), rows: rows)
        case .unpriced(let interval):
            return Loaded(group: group, rows: try await store.rowsWithoutRupees(in: interval))
        }
    }
}
