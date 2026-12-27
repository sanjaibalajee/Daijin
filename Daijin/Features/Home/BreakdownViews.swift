import DaijinCore
import SwiftUI

/// Every category of a period, with the targets the user set for a week.
struct CategoriesView: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model
    @State private var report: SpendingReport?
    @State private var isEditingTargets = false

    var body: some View {
        Page {
            if let report {
                ForEach(report.categories) { CategoryRow(part: $0, report: report) }
                    .navigationLinkIndicatorVisibility(.hidden)
                if !report.undecided.isZero {
                    UndecidedRow(report: report).navigationLinkIndicatorVisibility(.hidden)
                }
            }
        }
        .fadesIn(once: report != nil)
        .navigationTitle("Categories, \(period.title)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if period.unit == .week {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Targets", systemImage: "target") { isEditingTargets = true }
                        .accessibilityIdentifier("targets")
                }
            }
        }
        .sheet(isPresented: $isEditingTargets) {
            NavigationStack {
                TargetsView()
                    .ledgerDestinations()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isEditingTargets = false } }
                    }
            }
            .lockedByMoney()
            .presentsProblems()
        }
        .ledgerBottomBar()
        .task(id: model.revision) { report = await model.loadReport(for: period) ?? report }
    }
}

// MARK: - Rows

/// A name, its figure, and a thin bar on a scale its neighbors share.
struct BarRow: View {
    var name: String
    var figure: String
    var icon: String?
    /// The color of the kind of thing it is, on its icon and its bar.
    var tint: Tint?
    var part: Money
    var whole: Money
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.medium) {
            if let icon, !typeSize.isAccessibilitySize {
                if let tint { IconSlot(icon, tint: tint) } else { IconSlot(icon) }
            }
            VStack(alignment: .leading, spacing: Space.small) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
                layout {
                    Text(name).frame(maxWidth: .infinity, alignment: .leading)
                    Text(figure)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryInk)
                        .rollsDigits(figure)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        // "₹480 not counted yet" stays on one line, and a long name wraps instead.
                        .layoutPriority(1)
                }
                ThinBar(part, of: whole, tint: tint)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, Space.small)
        .frame(minHeight: Row.height)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct CategoryRow: View {
    var part: CategorySpending
    var report: SpendingReport

    var body: some View {
        let filter = LedgerFilter(
            interval: report.period.interval, category: part.category.map { .category($0.id) } ?? .uncategorized, isDecided: true
        )
        NavigationLink(value: LedgerRoute.evidence(.part(name, of: report.period.interval, filter))) {
            BarRow(
                name: name, figure: figure, icon: part.category?.outline ?? "circle.dashed",
                tint: SpendingCategory.tint(of: part.category?.id), part: part.total.confirmed,
                whole: report.categories.first?.total.confirmed ?? .zero
            )
        }
        .accessibilityIdentifier("category-\(part.category?.id.rawValue ?? "none")")
    }

    private var name: String { part.category?.name ?? "No category yet" }

    private var figure: String {
        part.target.map(part.total.figure(of:)) ?? part.total.figure
    }
}

/// Payments to people, until the user says what they were.
struct UndecidedRow: View {
    var report: SpendingReport

    var body: some View {
        let filter = LedgerFilter(interval: report.period.interval, isDecided: false)
        NavigationLink(value: LedgerRoute.evidence(.awaiting(filter, title: "Spending or transfer?"))) {
            FigureRow(name: "Spending or transfer?", figure: "\(report.undecided.formatted()) not counted yet", icon: "person")
        }
        .accessibilityIdentifier("undecided")
    }
}

/// One way of paying, with the mark it has in the bar above.
struct WayRow: View {
    var part: WaySpending
    var period: SpendingPeriod

    var body: some View {
        NavigationLink(value: LedgerRoute.evidence(.part(part.way.title, of: period.interval, LedgerFilter(interval: period.interval, way: part.way)))) {
            HStack(spacing: Space.medium) {
                IconSlot { WayMark(way: part.way).frame(width: Space.medium, height: Space.row) }
                FigureRow(name: part.way.title, figure: part.total.figure)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("way-\(part.way.rawValue)")
    }
}

struct FlowRows: View {
    var flow: CashFlow
    var period: SpendingPeriod

    var body: some View {
        if flow.hasMoneyIn {
            NavigationLink(value: LedgerRoute.evidence(.moneyIn(period.interval))) {
                FigureRow(name: "In", figure: SpendingTotal(confirmed: flow.arrived, awaiting: flow.arriving).figure, icon: "arrow.down.left")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("money-in")
        }
        NavigationLink(value: LedgerRoute.evidence(.part("Out", of: period.interval, LedgerFilter(interval: period.interval)))) {
            FigureRow(name: "Out", figure: flow.spent.figure, icon: "arrow.up.right")
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("money-out")
        if !flow.cardBills.isZero {
            NavigationLink(value: LedgerRoute.evidence(.billPayments(period.interval))) {
                FigureRow(name: "Card bills paid", figure: flow.cardBills.formatted(), icon: "creditcard")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bills-paid")
        }
    }
}

struct HabitRows: View {
    var habits: SpendingHabits
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model

    var body: some View {
        FigureRow(name: "A day", figure: habits.perDay.formatted()).accessibilityElement(children: .combine)
        FigureRow(name: "Days without spending", figure: "\(habits.quietDays) of \(habits.days)")
            .accessibilityElement(children: .combine)
        let day = habits.busiest.date
        let end = model.calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400
        NavigationLink(value: LedgerRoute.evidence(.day(DateInterval(start: day, end: end)))) {
            FigureRow(
                name: "Most in a day",
                figure: "\(day.formatted(.dateTime.weekday(.abbreviated).day())), \(habits.busiest.total.confirmed.formatted())"
            )
        }
        .accessibilityElement(children: .combine)
        if let largest = habits.largest {
            NavigationLink(value: LedgerRoute.entry(largest.id)) {
                FigureRow(name: "Largest", figure: "\(largest.entry.merchantName), \(largest.entry.amount.magnitude.formatted())")
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct MerchantLink: View {
    var merchant: MerchantSpending
    var period: SpendingPeriod

    var body: some View {
        let name = merchant.name.isEmpty ? "No name" : merchant.name
        NavigationLink(value: LedgerRoute.evidence(.part(name, of: period.interval, LedgerFilter(interval: period.interval, merchantKey: merchant.key)))) {
            MerchantRow(name: name, merchant: merchant)
        }
        .accessibilityIdentifier("merchant-row")
    }
}

extension SpendingTotal {
    /// What isn't counted yet is said on a line of its own, and never added in.
    var figure: String {
        if awaiting.isZero { return confirmed.formatted() }
        return confirmed.isZero ? "\(awaiting.formatted()) not counted yet" : "\(confirmed.formatted())\n\(awaiting.formatted()) not counted yet"
    }

    /// The same against a target or a limit.
    func figure(of most: Money) -> String {
        "\(confirmed.formatted()) of \(most.formatted())" + (awaiting.isZero ? "" : "\n\(awaiting.formatted()) not counted yet")
    }
}

// MARK: - History

/// Money in and out over the last periods, with one of them spelled out.
struct HistoryView: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model
    @State private var history: [PeriodFlow] = []
    @State private var selection: SpendingPeriod?
    @State private var hasLoaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.extraLarge) {
                if history.contains(where: { $0.flow.hasMoneyIn }) {
                    HStack(spacing: Space.large) {
                        key("In") { RoundedRectangle(cornerRadius: Radius.bar).strokeBorder(Tint.leaf.color, lineWidth: 1.5) }
                        key("Out") { RoundedRectangle(cornerRadius: Radius.bar).fill(Tint.sea.color) }
                    }
                    .accessibilityHidden(true)
                }
                FlowBars(history: history, selection: $selection)
                if let item = history.first(where: { $0.period == selection }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.period.title).fontWeight(.semibold).frame(minHeight: Row.target).accessibilityAddTraits(.isHeader)
                        FlowRows(flow: item.flow, period: item.period)
                        if item.isPartial {
                            Text("Records start partway").type(.sub).frame(minHeight: 28)
                        }
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.large)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            // Only a finger's choice moves. The first one comes with the bars.
            .motion(Motion.quick, value: hasLoaded ? selection : nil)
        }
        .fadesIn(once: hasLoaded)
        .pageGround()
        .navigationTitle(period.unit == .month ? "Months" : "Weeks")
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) { await load() }
    }

    private func key(_ name: String, @ViewBuilder _ mark: () -> some View) -> some View {
        HStack(spacing: Space.small) {
            mark().frame(width: Space.medium, height: Space.row)
            Text(name).type(.sub)
        }
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            history = try await store.history(through: period, calendar: model.calendar)
            if selection == nil { selection = history.last?.period }
            hasLoaded = true
        } catch {
            model.report(error)
        }
    }
}

// MARK: - Shops

/// How often and how much at each shop, with what isn't a habit kept apart.
struct MerchantsView: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model
    @State private var report: SpendingReport?

    var body: some View {
        Page {
            if let report {
                GapNotes(gaps: report.gaps, period: period.interval)
                if !report.total.awaiting.isZero {
                    NavigationLink(value: LedgerRoute.evidence(.awaiting(LedgerFilter(interval: period.interval)))) {
                        FigureRow(name: "Not counted yet", figure: report.total.awaiting.formatted())
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                }
                ForEach(MerchantSpending.Kind.allCases, id: \.self) { kind in
                    let merchants = report.merchants.filter { $0.kind == kind }
                    if !merchants.isEmpty {
                        Section {
                            ForEach(merchants) { MerchantLink(merchant: $0, period: period).navigationLinkIndicatorVisibility(.hidden) }
                        } header: {
                            Text(title(kind))
                                .type(.sub)
                                .textCase(nil)
                        }
                    }
                }
            }
        }
        .fadesIn(once: report != nil)
        .navigationTitle("Shops, \(period.title)")
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) { report = await model.loadReport(for: period) ?? report }
    }

    private func title(_ kind: MerchantSpending.Kind) -> String {
        switch kind {
        case .habit: "Everyday"
        case .oneOff: "Unusually large"
        case .commitment: "Rent, bills and yearly"
        case .unnamed: "Shop not known"
        }
    }
}

private struct MerchantRow: View {
    var name: String
    var merchant: MerchantSpending
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        layout {
            Text(name).lineLimit(2).layoutPriority(1)
            if let often {
                Text(often)
                    .type(.sub)
                    .monospacedDigit()
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: Space.small) }
            AmountText(money: merchant.total).fixedSize()
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// One purchase is its own average.
    private var often: String? {
        guard merchant.purchases > 1 else { return nil }
        let large = merchant.unusuallyLarge > 0 ? ", \(merchant.unusuallyLarge) large" : ""
        return "\(merchant.purchases) times\(large)"
    }

    private var spoken: String {
        var parts = [name, merchant.total.formatted(), merchant.purchases == 1 ? "1 purchase" : "\(merchant.purchases) purchases"]
        if merchant.purchases > 1, let average = merchant.average { parts.append("average \(average.formatted())") }
        if merchant.unusuallyLarge > 0, merchant.purchases > 1 { parts.append("\(merchant.unusuallyLarge) unusually large") }
        return parts.joined(separator: ", ")
    }
}
