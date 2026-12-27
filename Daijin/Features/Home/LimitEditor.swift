import DaijinCore
import SwiftUI

/// The one weekly limit, and the way to a target for a single category.
struct LimitEditor: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LimitForm(category: nil) { dismiss() }
                .ledgerDestinations()
                .navigationDestination(for: TargetsLink.self) { _ in TargetsView() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
        }
        .lockedByMoney()
        .presentsProblems()
        .presentationDetents([.medium, .large])
    }
}

private struct TargetsLink: Hashable {}

/// Every category with the number the user gave it, if any.
struct TargetsView: View {
    @Environment(AppModel.self) private var model
    @State private var targets: [CategoryTarget] = []

    var body: some View {
        Page {
            ForEach(model.categories) { category in
                NavigationLink {
                    TargetForm(category: category)
                } label: {
                    FigureRow(
                        name: category.name,
                        figure: targets.first { $0.categoryID == category.id }?.weekly.formatted() ?? "Off",
                        icon: category.outline
                    )
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityIdentifier("target-\(category.id.rawValue)")
            }
        }
        .navigationTitle("Weekly targets")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) {
            guard let store = model.store else { return }
            do { targets = try await store.categoryTargets() } catch { model.report(error) }
        }
    }
}

private struct TargetForm: View {
    var category: SpendingCategory
    @Environment(\.dismiss) private var dismiss

    var body: some View { LimitForm(category: category) { dismiss() } }
}

/// A number for the week, with what was spent beside it. The number is always
/// the user's: the usual figure is shown and never filled in.
private struct LimitForm: View {
    /// `nil` for the weekly limit.
    var category: SpendingCategory?
    var close: () -> Void

    private struct Loaded {
        var current: Money?
        var spent: SpendingTotal
        var undecided: Money
        var usual: UsualSpending?
    }

    @Environment(AppModel.self) private var model
    @State private var amountText = ""
    @State private var loaded: Loaded?
    @FocusState private var isFocused: Bool

    var body: some View {
        Page {
            AmountField(text: $amountText, isFocused: $isFocused)
            if let loaded, let today = model.today {
                let week = filter(today.week)
                link(.spent(today.week.days, week)) { FigureRow(name: "Spent", figure: loaded.spent.confirmed.formatted()) }
                    .accessibilityIdentifier("limit-spent")
                GapNotes(gaps: today.gaps, period: today.week)
                if !loaded.spent.awaiting.isZero {
                    link(.awaiting(week)) { FigureRow(name: "Not counted yet", figure: loaded.spent.awaiting.formatted()) }
                }
                if category == nil, !loaded.undecided.isZero {
                    link(.awaiting(LedgerFilter(interval: today.week, isDecided: false), title: "Spending or transfer?")) {
                        FigureRow(name: "Spending or transfer?", figure: loaded.undecided.formatted())
                    }
                }
                if let usual = loaded.usual {
                    link(.usual(usual, filter(nil))) {
                        FigureRow(name: "\(usual.weeks.count)-week average", figure: figure(usual.average))
                    }
                    .accessibilityIdentifier("usual")
                }
            }
            if category == nil {
                NavigationLink("Category targets", value: TargetsLink())
                    .accessibilityIdentifier("category-targets")
                Text(flexibleNames).foregroundStyle(Color.secondaryInk)
            }
            if loaded?.current != nil {
                Button(category == nil ? "Remove limit" : "Remove target", role: .destructive) { save(nil) }.foregroundStyle(.red)
            }
        }
        .navigationTitle(category?.name ?? "Weekly limit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(AmountInput.typed(amountText)) }
                    .disabled(AmountInput.typed(amountText) == nil)
                    .accessibilityIdentifier("save-limit")
            }
        }
        .task(id: model.revision) { await load() }
    }

    /// Leaving out what isn’t counted yet would make the average look smaller than it may be.
    private func figure(_ average: SpendingTotal) -> String {
        guard !average.awaiting.isZero else { return average.confirmed.formatted() }
        return "\(average.confirmed.formatted()), \(average.awaiting.formatted()) not counted yet"
    }

    private func link(_ evidence: Evidence, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: LedgerRoute.evidence(evidence), label: label)
            .navigationLinkIndicatorVisibility(.hidden)
    }

    private func filter(_ interval: DateInterval?) -> LedgerFilter {
        LedgerFilter(interval: interval, category: category.map { .category($0.id) }, flexibleOnly: category == nil)
    }

    /// What the limit covers. Purchases without a category count until sorted.
    private var flexibleNames: String {
        let names = model.categories.filter(\.isFlexible).map(\.name) + ["Unsorted"]
        return names.formatted(.list(type: .and, width: .narrow))
    }

    private func load() async {
        guard let store = model.store, let week = model.today?.week else { return }
        do {
            let current = if let category {
                try await store.categoryTargets().first { $0.categoryID == category.id }?.weekly
            } else {
                try await store.weeklyLimit()
            }
            let isFirst = loaded == nil
            loaded = Loaded(
                current: current,
                spent: try await store.spending(matching: filter(week)),
                undecided: try await store.spending(matching: LedgerFilter(interval: week, isDecided: false)).awaiting,
                usual: try await store.usualSpending(on: category?.id, now: model.now, calendar: model.calendar)
            )
            // Coming back from a list must not replace what was typed.
            guard isFirst else { return }
            if let current, amountText.isEmpty { amountText = AmountInput.fieldText(for: current) }
            isFocused = true
        } catch {
            model.report(error)
        }
    }

    private func save(_ limit: Money?) {
        Task {
            let what = category == nil ? "Weekly limit" : "Target"
            let saved = await model.perform("\(what) \(limit == nil ? "removed" : "saved")") { [category] store in
                if let category {
                    try await store.setCategoryTarget(limit, for: category.id)
                } else {
                    try await store.setWeeklyLimit(limit)
                }
                return nil
            }
            if saved { close() }
        }
    }
}
