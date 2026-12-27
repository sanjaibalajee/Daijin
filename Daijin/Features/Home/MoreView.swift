import DaijinCore
import SwiftUI

/// The rest of what a week or month has to say, one page behind Money: against
/// the time before, how it was paid, what came in, and where it went.
struct MoreView: View {
    var period: SpendingPeriod
    @Environment(AppModel.self) private var model
    @State private var report: SpendingReport?

    var body: some View {
        ScrollView {
            if let report {
                VStack(alignment: .leading, spacing: Space.extraLarge) {
                    against(report)
                    if !report.ways.isEmpty {
                        HomeSection("Paid with") {
                            if report.ways.contains(where: { $0.total.confirmed.minorUnits > 0 }) {
                                PartsBar(parts: report.ways).padding(.vertical, Space.small)
                            }
                            ForEach(report.ways) { WayRow(part: $0, period: period) }
                        }
                    }
                    if report.accounts.count > 1 { accounts(report) }
                    if report.flow.hasMoneyIn || !report.flow.cardBills.isZero || report.total != .zero {
                        HomeSection("In and out", all: .history(period), allName: "Earlier", id: "history") { FlowRows(flow: report.flow, period: period) }
                    }
                    if let habits = report.habits {
                        HomeSection("Habits") { HabitRows(habits: habits, period: period) }
                    }
                    if !report.merchants.isEmpty {
                        HomeSection("Shops", all: .merchants(period), id: "merchants") {
                            ForEach(report.merchants.prefix(5)) { MerchantLink(merchant: $0, period: period) }
                        }
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .fadesIn(once: report != nil)
        .pageGround()
        .navigationTitle(period.unit == .week && period.contains(model.now) ? "This week" : period.title)
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) { report = await model.loadReport(for: period) ?? report }
    }

    /// Beside the same days before, and the one category that moved most.
    private func against(_ report: SpendingReport) -> some View {
        VStack(spacing: 0) {
            if let comparison = report.comparison {
                NavigationLink(value: LedgerRoute.evidence(.comparison(comparison, title: period.title))) {
                    FigureRow(name: comparisonName, figure: comparison.previous.formatted())
                }
                .accessibilityIdentifier("comparison")
            }
            if let change = report.change {
                NavigationLink(value: LedgerRoute.evidence(.change(change))) {
                    HStack(spacing: Space.medium) {
                        IconSlot(change.category.outline, tint: change.category.tint)
                        FigureRow(
                            name: change.category.name, figure: "\(change.difference.magnitude.formatted()) \(change.isIncrease ? "more" : "less")",
                            symbol: change.isIncrease ? "arrow.up" : "arrow.down"
                        )
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(change))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("change-card")
            }
            if period.unit == .week, period.contains(model.now) { WeeklyLimitRow() }
        }
        .buttonStyle(PressableStyle())
    }

    private func accounts(_ report: SpendingReport) -> some View {
        HomeSection("Cards and accounts") {
            let most = report.accounts.map(\.total.confirmed).max { $0.minorUnits < $1.minorUnits } ?? .zero
            ForEach(report.accounts) { part in
                let filter = LedgerFilter(interval: period.interval, accountID: part.account.id)
                NavigationLink(value: LedgerRoute.evidence(.part(part.account.fullName, of: period.interval, filter))) {
                    BarRow(
                        name: part.account.fullName, figure: part.total.figure, icon: part.account.symbol,
                        tint: part.account.kind.tint, part: part.total.confirmed, whole: most
                    )
                }
                .accessibilityIdentifier("account-row")
            }
        }
    }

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

/// The user's own limit for a week, and the way to change it.
struct WeeklyLimitRow: View {
    @Environment(AppModel.self) private var model
    @State private var isEditing = false

    var body: some View {
        Button { isEditing = true } label: {
            FigureRow(name: "Weekly limit", figure: model.today?.limit.map { $0.spent.figure(of: $0.limit) } ?? "Off")
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("limit-card")
        .sheet(isPresented: $isEditing) { LimitEditor() }
    }
}

extension Account.Kind {
    var tint: Tint {
        switch self {
        case .creditCard: .iris
        case .bank: .sea
        case .cash: .stone
        }
    }
}
