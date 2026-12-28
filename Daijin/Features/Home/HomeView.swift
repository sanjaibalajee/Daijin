import DaijinCore
import SwiftUI

/// The Money tab. One answer at the top, what this week or month went on, the
/// cards and the last payments. Everything else is one page further.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?
    /// Kept while it is read: the file goes with it.
    @State private var statement: OpenedStatement?

    private enum Sheet: String, Identifiable {
        case settings, budget, sources, add, statement
        var id: Self { self }
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.moneyPath) {
            Group {
                if model.isMoneyOn { month } else { MoneyIntro() }
            }
            .lockedByMoney()
            .navigationTitle("Money")
            .navigationBarTitleDisplayMode(.inline)
            .marksSample(model.isDemo)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { sheet = .settings }
                        .accessibilityIdentifier("settings")
                }
                if model.isMoneyOn, !model.isMoneyLocked {
                    ToolbarItem(placement: .topBarTrailing) { AddEntryButton() }
                }
            }
            .ledgerDestinations()
        }
        .sheet(item: $sheet, onDismiss: { statement = nil }) { sheet in
            switch sheet {
            case .settings: SettingsView(opensOn: .money)
            case .budget: BudgetEditor()
            case .sources: SourcesSheet()
            case .add: EntryEditor(mode: .add)
            case .statement: StatementImportSheet()
            }
        }
        .onChange(of: model.wantsWeek || model.wantsBills, initial: true) { openReminder() }
        // While Money is locked these two wait, and open once it isn’t.
        .onChange(of: model.isMoneyLocked ? nil : model.statementToOpen?.id, initial: true) { openStatement() }
        .onChange(of: model.wantsEntry && !model.isMoneyLocked, initial: true) { openEntry() }
        // These hang beside the page, so the lock on it doesn’t take them along.
        // Settings has pages that are about other things, and locks its own.
        .onChange(of: model.isMoneyLocked) { _, isLocked in
            if isLocked, sheet != .settings { sheet = nil }
        }
        .onChange(of: model.statements.step == nil) { _, isClosed in
            if isClosed, sheet == .statement { sheet = nil }
        }
        // Swiped away, what was read from the file goes as well.
        .onChange(of: sheet) { old, new in if old == .statement, new == nil { model.statements.close() } }
        #if DEBUG
        .modifier(MoneyDebugPages())
        .onAppear {
            guard SettingsDebug.screen != nil, !SettingsDebug.isSpent else { return }
            SettingsDebug.isSpent = true
            sheet = .settings
        }
        #endif
    }

    private var month: some View {
        ScrollView {
            if let report = model.report {
                let isCurrent = report.period.contains(model.now)
                VStack(alignment: .leading, spacing: Space.extraLarge) {
                    VStack(alignment: .leading, spacing: 0) {
                        ReviewLink(count: model.reviewItems.count)
                        if isCurrent { bills(urgent: true) }
                        PeriodControl(period: report.period)
                        MoneyAnswerView(report: report) { sheet = .budget }
                    }
                    if awaitsFirstPayment(report) {
                        FirstSource { sheet = .sources }
                    } else {
                        PeriodFigures(report: report)
                        WentOn(report: report)
                    }
                    // Limits and bills are about today, not about a past period.
                    if isCurrent, !model.cards.isEmpty {
                        HomeSection("Cards") {
                            bills(urgent: false)
                            CardsRow(cards: model.cards, report: report).padding(.top, Space.half)
                        }
                    }
                    // It is the way to Activity, which has every payment, so also there while the period is empty.
                    if !awaitsFirstPayment(report) {
                        HomeSection("Latest", all: .activity, id: "activity") {
                            ForEach(report.recent) { row in
                                NavigationLink(value: LedgerRoute.entry(row.id)) { EntryRowView(row: row, showsDate: true) }
                            }
                        }
                    }
                    if !awaitsFirstPayment(report) {
                        NavigationLink(value: LedgerRoute.more(report.period)) {
                            HStack(spacing: Space.medium) {
                                IconSlot("chart.bar.xaxis", tint: .leaf)
                                Text("More about \(report.period.name(now: model.now, calendar: model.calendar))")
                                Spacer(minLength: Space.medium)
                                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
                            }
                            .frame(minHeight: Row.height)
                            .contentShape(.rect)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Ways of paying, money in, shops and habits")
                        .accessibilityIdentifier("more")
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .refreshable { await checkMail() }
        .pageGround()
        .ledgerBottomBar()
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
        let unpaid = model.cards.unpaidBills(now: model.now)
        let soon = unpaid.filter { $0.bill?.isUrgent(now: model.now, reminder: model.dueReminder.reminder) == true }
        ForEach(urgent ? soon : soon.isEmpty ? Array(unpaid.prefix(1)) : []) { standing in
            if let bill = standing.bill { NextBillRow(standing: standing, bill: bill) }
        }
    }

    /// Asks Gmail for what is new, then reads the ledger again.
    private func checkMail() async {
        if !model.isDemo, model.gmail.summary?.connection.hasImported == true { await model.gmail.refreshAndWait() }
        await model.refresh()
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

    /// A statement opened from Mail or Files is read at once, and shown.
    private func openStatement() {
        guard !model.isMoneyLocked, let file = model.statementToOpen else { return }
        model.statementToOpen = nil
        statement = file
        Task {
            await model.statements.open(file.url)
            // An unreadable file has already said so.
            if model.statements.step == nil {
                statement = nil
            } else if model.isMoneyLocked {
                // Locked while it was read.
                statement = nil
                model.statements.close()
            } else {
                sheet = .statement
            }
        }
    }

    private func openEntry() {
        guard model.wantsEntry, !model.isMoneyLocked else { return }
        model.wantsEntry = false
        sheet = .add
    }
}

/// Before the first payment: the cat, one line and the one way on. The cat is
/// small, so the button stands above the tab bar on the smallest iPhone.
private struct FirstSource: View {
    var connect: () -> Void

    var body: some View {
        VStack(spacing: Space.large) {
            CatNote("Your bank’s emails, Apple Pay or a statement can fill this page for you.", .wallet, width: 104)
            Button(action: connect) { WideLabel("Add payments automatically") }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityHint("Shows where payments can come from")
                .accessibilityIdentifier("first-source")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.large)
    }
}

// MARK: - Review

/// What waits for a look, with how many. Not there when nothing does.
private struct ReviewLink: View {
    var count: Int

    var body: some View {
        if count > 0 {
            NavigationLink(value: LedgerRoute.review) {
                HStack(spacing: Space.medium) {
                    IconSlot("tray", tint: .persimmon)
                    Text(count == 1 ? "1 to look at" : "\(count) to look at").rollsDigits(count)
                    Spacer(minLength: Space.medium)
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Color.secondaryInk)
                }
                .frame(minHeight: Row.height)
                .contentShape(.rect)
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

/// Which week or month this is, the steps through them, and the choice of the two.
private struct PeriodControl: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model
    @Namespace private var glass

    private var isCurrent: Bool { period.contains(model.now) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                steps
                Spacer(minLength: Space.small)
                units
            }
            // The largest text needs a line for each.
            VStack(alignment: .leading, spacing: Space.half) {
                units
                steps
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: period)
    }

    private var steps: some View {
        HStack(spacing: 0) {
            Button("Earlier", systemImage: "chevron.left") { show(period.previous(model.calendar)) }
                .buttonStyle(StepStyle(alignment: .leading))
                .accessibilityIdentifier("earlier")
            Button { show(SpendingPeriod(period.unit, containing: model.now, calendar: model.calendar)) } label: {
                Text(period.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
                    .frame(minHeight: Row.target)
                    .contentShape(.rect)
            }
            .buttonStyle(TitleStyle())
            .disabled(isCurrent)
            .accessibilityHint(isCurrent ? "" : "Returns to now")
            .accessibilityIdentifier("period")
            Button("Later", systemImage: "chevron.right") { show(period.next(model.calendar)) }
                .buttonStyle(StepStyle(alignment: .trailing))
                .disabled(isCurrent)
                .accessibilityIdentifier("later")
        }
    }

    private var units: some View {
        HStack(spacing: 0) {
            unit(.week, "Week")
            unit(.month, "Month")
        }
        .floatingSurface(isInteractive: true)
        .motion(Motion.quick, value: period.unit)
    }

    /// Two words, the chosen one on the page's color. Switching keeps to the same
    /// days as far as it can.
    private func unit(_ unit: SpendingPeriod.Unit, _ title: String) -> some View {
        let isChosen = period.unit == unit
        return Button {
            guard !isChosen else { return }
            let other = SpendingPeriod(unit, containing: isCurrent ? model.now : period.interval.start, calendar: model.calendar)
            Task { await model.show(other, remembersUnit: true) }
        } label: {
            Text(title)
                .font(TextRole.sub.font)
                .fontWeight(isChosen ? .semibold : .regular)
                .foregroundStyle(isChosen ? Color.primary : Color.secondaryInk)
                .padding(.horizontal, Space.medium)
                .frame(minHeight: Row.target)
                .background {
                    if isChosen {
                        Capsule().fill(Tint.leaf.color.opacity(0.24)).padding(Space.half).matchedGeometryEffect(id: "unit", in: glass)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(TitleStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func show(_ period: SpendingPeriod) { Task { await model.show(period) } }
}

/// An arrow with room around it for a finger. The first one stands at the page's edge.
private struct StepStyle: ButtonStyle {
    var alignment: Alignment
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .foregroundStyle(.primary)
            .opacity(!isEnabled ? 0.25 : configuration.isPressed ? 0.5 : 1)
            .frame(minWidth: alignment == .leading ? 32 : Row.target, minHeight: Row.target, alignment: alignment == .leading ? .leading : .center)
            .contentShape(Rectangle().inset(by: alignment == .leading ? -6 : 0))
    }
}

/// Keeps its own ink, also while there is nowhere to return to.
private struct TitleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

extension SpendingPeriod {
    /// "December", "this week", or a past week by its days.
    func name(now: Date, calendar: Calendar) -> String {
        unit == .week && contains(now) ? "this week" : title
    }
}

// MARK: - Swipe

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

extension View {
    func stepsThroughTime(from period: SpendingPeriod) -> some View { modifier(StepsThroughTime(period: period)) }
}

// MARK: - Chart

/// How the days added up, and the day a finger is on.
private struct PeriodFigures: View {
    var report: SpendingReport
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
            }
            // Only for whoever set one: the budget already has its share of the week above.
            if period.unit == .week, period.contains(model.now), model.today?.limit != nil { WeeklyLimitRow() }
        }
        .buttonStyle(PressableStyle())
    }

    private func end(of day: Date) -> Date { model.calendar.date(byAdding: .day, value: 1, to: day) ?? day + 86_400 }
}

// MARK: - Sections

/// The categories, each in its color: once side by side, then one by one.
private struct WentOn: View {
    var report: SpendingReport

    private static let few = 5

    var body: some View {
        if !report.categories.isEmpty || !report.undecided.isZero {
            HomeSection("What it went on", all: report.categories.count > Self.few ? .categories(report.period) : nil, id: "categories") {
                if report.categories.contains(where: { $0.total.confirmed.minorUnits > 0 }) {
                    CategoriesBar(parts: report.categories).padding(.vertical, Space.small)
                }
                ForEach(report.categories.prefix(Self.few)) { CategoryRow(part: $0, report: report) }
                if !report.undecided.isZero { UndecidedRow(report: report) }
            }
        }
    }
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
