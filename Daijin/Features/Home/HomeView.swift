import DaijinCore
import SwiftUI

/// The Money tab. A week or a month: how much, on what, how it was paid, and
/// what came in. Review and Activity open from here.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case settings, limit, budget, sources
        var id: Self { self }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.moneyPath) {
            ScrollView {
                if let report = model.report {
                    let isCurrent = report.period.contains(model.now)
                    VStack(alignment: .leading, spacing: Space.extraLarge) {
                        VStack(alignment: .leading, spacing: 0) {
                            ReviewLink(count: model.reviewItems.count)
                            if isCurrent { bills(urgent: true) }
                            PeriodControl(period: report.period)
                            SpentSoFar(report: report) { sheet = .budget }
                        }
                        if awaitsFirstPayment(report) {
                            Button { sheet = .sources } label: {
                                ActionRow(symbol: "arrow.down.circle", title: "Add payments by themselves")
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityHint("Shows where payments can come from")
                            .accessibilityIdentifier("first-source")
                        } else {
                            PeriodFigures(report: report) { sheet = .limit }
                        }
                        // Limits and bills are about today, not about a past period.
                        if isCurrent, !model.cards.isEmpty {
                            HomeSection("Cards") {
                                bills(urgent: false)
                                CardsRow(cards: model.cards, report: report).padding(.top, Space.half)
                            }
                        }
                        HomeSections(report: report)
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.small)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.ground)
            .navigationTitle("Money")
            .navigationBarTitleDisplayMode(.inline)
            .marksSample(model.isDemo)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { sheet = .settings }
                        .accessibilityIdentifier("settings")
                }
                ToolbarItem(placement: .topBarTrailing) { AddEntryButton() }
            }
            .ledgerBottomBar()
            .ledgerDestinations()
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .settings: SettingsView()
            case .limit: LimitEditor()
            case .budget: BudgetEditor()
            case .sources: SourcesSheet()
            }
        }
        .onChange(of: model.wantsWeek || model.wantsBills, initial: true) { openReminder() }
        #if DEBUG
        .modifier(MoneyDebugPages())
        .onAppear {
            guard SettingsDebug.screen != nil, !SettingsDebug.isSpent else { return }
            SettingsDebug.isSpent = true
            sheet = .settings
        }
        #endif
    }

    /// Nothing here yet and nothing that brings it: a flat line would only look broken.
    private func awaitsFirstPayment(_ report: SpendingReport) -> Bool {
        !model.isDemo && report.period.contains(model.now) && report.recent.isEmpty && report.total == .zero && model.cards.isEmpty
            && model.gmail.summary == nil && model.wallet.summary == nil && model.messages.allSatisfy { $0.summary == nil }
    }

    /// What has to be paid soon stands above everything. Otherwise only the next
    /// bill is worth a line.
    @ViewBuilder
    private func bills(urgent: Bool) -> some View {
        let unpaid = model.cards.unpaidBills
        let soon = unpaid.filter { $0.bill?.isUrgent(now: model.now, reminder: model.dueReminder.reminder) == true }
        ForEach(urgent ? soon : soon.isEmpty ? Array(unpaid.prefix(1)) : []) { standing in
            if let bill = standing.bill { NextBillRow(standing: standing, bill: bill) }
        }
    }

    /// Someone tapped a reminder, which is about their own week or their own bill.
    private func openReminder() {
        guard model.wantsWeek || model.wantsBills else { return }
        guard !model.isDemo else {
            // The other ledger brings its own Money, which carries on from here.
            Task { await model.startPersonal() }
            return
        }
        let unit: SpendingPeriod.Unit? = model.wantsWeek ? .week : nil
        model.wantsWeek = false
        model.wantsBills = false
        sheet = nil
        model.moneyPath = []
        Task {
            // `model.now` may still be from the last visit.
            await model.refresh()
            await model.show(SpendingPeriod(unit ?? model.report?.period.unit ?? .month, containing: model.now, calendar: model.calendar))
        }
    }
}

// MARK: - Review

/// What waits for a look, with how many. Not there when nothing does.
private struct ReviewLink: View {
    var count: Int

    var body: some View {
        if count > 0 {
            NavigationLink(value: LedgerRoute.review) {
                FigureRow(name: "Review", figure: "\(count)", icon: "tray")
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count == 1 ? "Review, 1 to look at" : "Review, \(count) to look at")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("review")
        }
    }
}

// MARK: - Period

/// Week or month, the steps through them, and which one this is.
private struct PeriodControl: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model

    private var isCurrent: Bool { period.contains(model.now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    units
                    Spacer(minLength: Space.medium)
                    steps
                }
                // The largest text needs a line for each.
                VStack(alignment: .leading, spacing: 0) {
                    units
                    steps
                }
            }
            Button { show(SpendingPeriod(period.unit, containing: model.now, calendar: model.calendar)) } label: {
                Text(period.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(TitleStyle())
            .disabled(isCurrent)
            .accessibilityHint(isCurrent ? "" : "Returns to now")
            .accessibilityIdentifier("period")
        }
        .sensoryFeedback(Haptic.selection, trigger: period)
    }

    private var units: some View {
        HStack(spacing: Space.medium) {
            unit(.week, "Week")
            unit(.month, "Month")
        }
    }

    private var steps: some View {
        HStack(spacing: 0) {
            Button("Earlier", systemImage: "chevron.left") { show(period.previous(model.calendar)) }
                .buttonStyle(StepStyle())
                .accessibilityIdentifier("earlier")
            Button("Later", systemImage: "chevron.right") { show(period.next(model.calendar)) }
                .buttonStyle(StepStyle())
                .disabled(isCurrent)
                .accessibilityIdentifier("later")
        }
    }

    /// Two words, the chosen one in ink. Switching keeps to the same days as far as it can.
    private func unit(_ unit: SpendingPeriod.Unit, _ title: String) -> some View {
        let isChosen = period.unit == unit
        return Button {
            guard !isChosen else { return }
            let other = SpendingPeriod(unit, containing: isCurrent ? model.now : period.interval.start, calendar: model.calendar)
            Task { await model.show(other, remembersUnit: true) }
        } label: {
            Text(title)
                .fontWeight(isChosen ? .semibold : .regular)
                .foregroundStyle(isChosen ? Color.primary : Color.secondaryInk)
                .frame(minHeight: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(TitleStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func show(_ period: SpendingPeriod) { Task { await model.show(period) } }
}

/// An arrow with room around it for a finger. The pair stands at the page's edge.
private struct StepStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .foregroundStyle(.primary)
            .opacity(!isEnabled ? 0.25 : configuration.isPressed ? 0.5 : 1)
            .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
            .contentShape(.rect)
    }
}

/// Keeps its own ink, also while there is nowhere to return to.
private struct TitleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

// MARK: - Total

/// The number that matters, with the cat looking over the line below it. A
/// sideways swipe steps through time.
private struct SpentSoFar: View {
    var report: SpendingReport
    var editBudget: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    private var period: SpendingPeriod { report.period }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: LedgerRoute.evidence(.spent(period.title, LedgerFilter(interval: period.interval)))) {
                HeroAmount(money: report.total.confirmed)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Spent, \(period.title), \(report.total.confirmed.formatted())")
            .accessibilityHint("Shows the purchases")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("period-total")

            // The cat shares these lines, so it can never cover the number. The
            // largest text sizes need the whole width.
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    if period.unit == .month {
                        budget
                        if let perDay { line(perDay).accessibilityIdentifier("budget-day") }
                    }
                    if !report.total.awaiting.isZero { awaiting }
                    GapNotes(gaps: report.gaps, period: period.interval)
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    CatView(pose: .peek)
                        .frame(width: Self.catWidth)
                        .padding(.bottom, -Self.catWidth * CatView.pawShare)
                }
            }
            .zIndex(1)
        }
        .stepsThroughTime(from: period)
    }

    private static let catWidth: CGFloat = 64

    @ViewBuilder
    private var budget: some View {
        if period.contains(model.now) {
            Button(action: editBudget) { line(budgetText ?? "Set a budget") }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("budget")
        } else if let budgetText {
            line(budgetText).accessibilityIdentifier("budget")
        }
    }

    private var budgetText: String? {
        guard let budget = report.budget else { return nil }
        let left = budget.remaining
        return "of \(budget.amount.formatted()), \(left.magnitude.formatted()) \(left.isNegative ? "over" : budget.pace == nil ? "under" : "left")"
    }

    /// "₹2,388 a day for 8 days": what is left, over the days left with today. Gone when nothing is.
    private var perDay: String? {
        guard period.contains(model.now), let left = report.budget?.remaining, left.minorUnits > 0 else { return nil }
        let today = model.calendar.startOfDay(for: model.now)
        guard let days = model.calendar.dateComponents([.day], from: today, to: period.interval.end).day, days > 1 else { return nil }
        // Whole rupees, and never more than there is.
        let rupees = left.minorUnits / 100 / Int64(days)
        return rupees > 0 ? "\(Money.inr(paise: rupees * 100).formatted()) a day for \(days) days" : nil
    }

    private var awaiting: some View {
        NavigationLink(value: LedgerRoute.evidence(.awaiting(LedgerFilter(interval: period.interval)))) {
            line("\(report.total.awaiting.formatted()) not counted yet", symbol: "clock")
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(report.total.awaiting.formatted()) not in the total yet")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("awaiting")
    }

    private func line(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: Space.half) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).monospacedDigit().rollsDigits(text)
        }
        .foregroundStyle(Color.secondaryInk)
        .frame(minHeight: Row.target)
        .contentShape(.rect)
    }
}

/// A sideways swipe shows the period before or after.
private struct StepsThroughTime: ViewModifier {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.contentShape(.rect).gesture(SidewaysPan(ended: { distance in
            guard abs(distance) > 60 else { return }
            let next = distance > 0 ? period.previous(model.calendar) : period.next(model.calendar)
            Task { await model.show(next) }
        }))
    }
}

private extension View {
    func stepsThroughTime(from period: SpendingPeriod) -> some View { modifier(StepsThroughTime(period: period)) }
}

// MARK: - Chart

private struct PeriodFigures: View {
    var report: SpendingReport
    var editLimit: () -> Void
    @Environment(AppModel.self) private var model
    @State private var picked: Picked?

    /// A finger's day belongs to one period only.
    private struct Picked: Equatable {
        var period: SpendingPeriod
        var day: Int
    }

    private var period: SpendingPeriod { report.period }

    private var selection: Binding<Int?> {
        Binding { picked?.period == period ? picked?.day : nil } set: { day in picked = day.map { Picked(period: period, day: $0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            switch period.unit {
            case .week: WeekBars(days: report.days).padding(.bottom, Space.small).stepsThroughTime(from: period)
            case .month: MonthLine(report: report, selection: selection)
            }
            if let selected = selection.wrappedValue, let day = DayInMonth(report, day: selected) {
                NavigationLink(value: LedgerRoute.evidence(.day(DateInterval(start: day.date, end: end(of: day.date))))) {
                    FigureRow(
                        name: day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                        figure: day.figure
                    )
                }
                .accessibilityIdentifier("picked-day")
            } else if let budget = report.budget, let over = budget.overPace {
                FigureRow(
                    name: budget.daysLeft == 1 ? "Last day" : "\(budget.daysLeft) days left",
                    figure: over.isZero ? "On an even pace" : "\(over.magnitude.formatted()) \(over.isNegative ? "under" : "over") an even pace"
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("pace")
            }
            if let comparison = report.comparison {
                NavigationLink(value: LedgerRoute.evidence(.comparison(comparison, title: period.title))) {
                    FigureRow(name: comparisonName, figure: comparison.previous.formatted())
                }
                .accessibilityIdentifier("comparison")
            }
            if let change = report.change {
                NavigationLink(value: LedgerRoute.evidence(.change(change))) {
                    FigureRow(
                        name: change.category.name, figure: change.difference.magnitude.formatted(),
                        symbol: change.isIncrease ? "arrow.up" : "arrow.down"
                    )
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(change))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("change-card")
            }
            if period.unit == .week, period.contains(model.now) {
                Button(action: editLimit) {
                    FigureRow(
                        name: "Weekly limit",
                        figure: model.today?.limit.map { $0.spent.figure(of: $0.limit) } ?? "Off"
                    )
                }
                .accessibilityIdentifier("limit-card")
            }
        }
        .buttonStyle(PressableStyle())
    }

    private func end(of day: Date) -> Date { model.calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400 }

    private var comparisonName: String {
        let before = period.previous(model.calendar), isCurrent = period.contains(model.now)
        return switch period.unit {
        case .week: isCurrent ? "Last week by now" : "The week before"
        case .month: isCurrent ? "\(before.title) by now" : before.title
        }
    }

    private func spoken(_ change: SpendingChange) -> String {
        "\(change.category.name) is \(change.isIncrease ? "up" : "down") \(change.difference.magnitude.formatted()) on the same days of the \(period.unit == .week ? "week" : "month") before"
    }
}

// MARK: - Sections

private struct HomeSections: View {
    var report: SpendingReport

    private var period: SpendingPeriod { report.period }

    var body: some View {
        if !report.categories.isEmpty || !report.undecided.isZero {
            HomeSection("Categories", all: report.categories.count > Self.few ? .categories(period) : nil, id: "categories") {
                ForEach(report.categories.prefix(Self.few)) { CategoryRow(part: $0, report: report) }
                if !report.undecided.isZero { UndecidedRow(report: report) }
            }
        }
        if !report.ways.isEmpty {
            HomeSection("Paid with") {
                if report.ways.contains(where: { $0.total.confirmed.minorUnits > 0 }) {
                    PartsBar(parts: report.ways).padding(.vertical, Space.small)
                }
                ForEach(report.ways) { WayRow(part: $0, period: period) }
            }
        }
        if report.accounts.count > 1 {
            HomeSection("Cards and accounts") {
                let most = report.accounts.map(\.total.confirmed).max { $0.minorUnits < $1.minorUnits } ?? .zero
                ForEach(report.accounts) { part in
                    let filter = LedgerFilter(interval: period.interval, accountID: part.account.id)
                    NavigationLink(value: LedgerRoute.evidence(.part(part.account.fullName, of: period.interval, filter))) {
                        BarRow(name: part.account.fullName, figure: part.total.figure, icon: part.account.symbol, part: part.total.confirmed, whole: most)
                    }
                    .accessibilityIdentifier("account-row")
                }
            }
        }
        if report.flow.hasMoneyIn || !report.flow.cardBills.isZero || report.total != .zero {
            HomeSection("Money", all: .history(period), allName: "History", id: "history") { FlowRows(flow: report.flow, period: period) }
        }
        if let habits = report.habits {
            HomeSection("Habits") { HabitRows(habits: habits, period: period) }
        }
        if !report.merchants.isEmpty {
            HomeSection("Merchants", all: .merchants(period), id: "merchants") {
                ForEach(report.merchants.prefix(Self.few)) { MerchantLink(merchant: $0, period: period) }
            }
        }
        // Always there: it is the way to Activity, which has every entry.
        HomeSection("Latest", all: .activity, id: "activity") {
            ForEach(report.recent) { row in
                NavigationLink(value: LedgerRoute.entry(row.id)) { EntryRowView(row: row, showsDate: true) }
            }
        }
    }

    private static let few = 5
}

/// A short heading, its rows, and the way to the rest of them.
struct HomeSection<Content: View>: View {
    var title: String
    var all: LedgerRoute?
    var allName: String
    var id: String
    @ViewBuilder var content: Content

    init(_ title: String, all: LedgerRoute? = nil, allName: String = "All", id: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.all = all
        self.allName = allName
        self.id = id
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.medium)
                if let all {
                    NavigationLink(value: all) {
                        Text(allName).foregroundStyle(Color.secondaryInk).frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                    }
                    .accessibilityLabel("\(allName), \(title)")
                    .accessibilityIdentifier(id)
                }
            }
            .frame(minHeight: Row.target)
            content
        }
        .buttonStyle(PressableStyle())
    }
}
