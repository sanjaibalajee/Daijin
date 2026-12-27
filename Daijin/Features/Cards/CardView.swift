import DaijinCore
import SwiftUI

/// One card: how much of its limit is used, the bill, and what was bought since
/// the last statement.
struct CardView: View {
    var accountID: Account.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var report: CardReport?
    @State private var sheet: Sheet?
    /// Paid just now, from this page: worth a dance.
    @State private var justPaid: CardBill.ID?

    private enum Sheet: Identifiable {
        case limit(CardStanding)
        case bill(BillEditor.Subject)
        case account(Account)

        var id: String {
            switch self {
            case .limit: "limit"
            case .bill: "bill"
            case .account: "account"
            }
        }
    }

    var body: some View {
        ScrollView {
            if let report {
                VStack(alignment: .leading, spacing: Space.extraLarge) {
                    VStack(alignment: .leading, spacing: Space.medium) {
                        PaymentCard(account: report.standing.account, look: model.cards.look(of: report.standing.account))
                            .frame(maxWidth: 420)
                            .frame(maxWidth: .infinity)
                        limit(report.standing)
                    }
                    bill(report.standing)
                    spending(report)
                    if !report.earlierBills.isEmpty {
                        HomeSection("Earlier bills") {
                            ForEach(report.earlierBills) { status in
                                BillRow(status: status) { sheet = .bill(.saved(status)) }
                                if !status.isPaid { paidButton(status) }
                            }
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
        .navigationTitle(report?.standing.account.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { if let account = report?.standing.account { sheet = .account(account) } }
                    .disabled(report == nil)
            }
        }
        .ledgerBottomBar()
        .task(id: model.revision) { await load() }
        .motion(Motion.arrive, value: justPaid)
        .sensoryFeedback(Haptic.cat, trigger: justPaid) { $1 != nil }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .limit(let standing): CreditLimitEditor(subject: .card(standing))
            case .bill(let subject): BillEditor(subject: subject)
            case .account(let account): AccountEditor(account: account, isNew: false)
            }
        }
    }

    // MARK: - Limit

    private func limit(_ standing: CardStanding) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let used = standing.used, let limit = standing.limit {
                FigureRow(name: standing.usedName, figure: "\(used.formatted()) of \(limit.amount.formatted())")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("used")
                ThinBar(used, of: limit.amount, tint: standing.limitTint).padding(.bottom, Space.small)
            } else if standing.limit != nil {
                FigureRow(name: "Used", figure: "Not known").accessibilityElement(children: .combine).accessibilityIdentifier("used")
            }
            if let available = standing.available {
                // The row above has the date, if there is one.
                FigureRow(name: standing.used == nil || standing.limit == nil ? "Available, \(standing.seenAt?.bankDay ?? "")" : "Available", figure: available.formatted())
                    .accessibilityElement(children: .combine)
            }
            Button { sheet = .limit(standing) } label: {
                FigureRow(name: "Limit", figure: standing.limit?.amount.formatted() ?? "Add")
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("limit")
            let others = model.accounts.filter { standing.sharing.contains($0.id) }
            if !others.isEmpty {
                FigureRow(name: "Shared with", figure: others.map(\.fullName).formatted(.list(type: .and)))
                    .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - Bill

    private func bill(_ standing: CardStanding) -> some View {
        HomeSection("Bill") {
            if let status = standing.bill {
                BillRow(status: status) { sheet = .bill(.saved(status)) }
                if !status.isPaid, let minimum = status.bill.minimum {
                    FigureRow(name: "Pay at least", figure: minimum.formatted()).accessibilityElement(children: .combine)
                }
                ForEach(status.payments) { row in
                    NavigationLink(value: LedgerRoute.entry(row.id)) {
                        FigureRow(name: "Paid \(row.entry.occurredAt.bankDay)", figure: row.entry.amount.magnitude.formatted())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bill-payment")
                }
                if status.isPartlyPaid {
                    FigureRow(name: "Left", figure: status.remaining.formatted()).accessibilityElement(children: .combine)
                }
                if !status.isPaid {
                    paidButton(status)
                } else if justPaid == status.id {
                    CatNote("Paid. Nothing more to do.", CatMotion.Clip.dance, width: 96)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.medium)
                        .transition(.opacity)
                }
            }
            // The next one can come before this one is paid.
            if standing.bill.map({ $0.isPaid || $0.daysLeft(now: model.now) < 0 }) ?? true {
                Button { sheet = .bill(.new(accountID)) } label: { ActionLabel("Add a bill", "plus") }
                    .accessibilityIdentifier("add-bill")
            }
        }
    }

    private func paidButton(_ status: BillStatus) -> some View {
        Button("Mark as paid", systemImage: "checkmark") { markPaid(status) }
            .buttonStyle(.quietCapsule(.leaf))
            .padding(.vertical, Space.small)
            .accessibilityLabel("Mark as paid, \(status.due(now: model.now).lowercasedFirst)")
            .accessibilityIdentifier("mark-paid")
    }

    /// Records the rest of the bill as paid. The bank account's own email pairs
    /// with it, and the card's is a question in Review.
    private func markPaid(_ status: BillStatus) {
        let now = model.now, card = accountID
        Task {
            let isSaved = await model.perform("Marked as paid") { store in
                try await store.add(EntryDraft(
                    kind: .cardRepayment, amount: status.remaining, accountID: card, paymentMethod: .bankTransfer,
                    occurredAt: status.paymentDate(now: now)
                ), now: now).undo
            }
            if isSaved { justPaid = status.id }
        }
    }

    // MARK: - Spending

    @ViewBuilder
    private func spending(_ report: CardReport) -> some View {
        let filter = LedgerFilter(interval: report.cycle, accountID: accountID)
        let title = report.isStatementCycle ? "Since \(report.cycle.start.bankDay)" : SpendingPeriod(.month, containing: model.now, calendar: model.calendar).title
        if !report.payments.isEmpty {
            HomeSection(title, all: .evidence(.spent(title, filter)), id: "card-spending") {
                FigureRow(name: "Spent", figure: report.total.figure)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("card-total")
                ForEach(report.categories) { part in
                    let name = part.category?.name ?? "No category yet"
                    let match = LedgerFilter(
                        interval: report.cycle, category: part.category.map { .category($0.id) } ?? .uncategorized, accountID: accountID
                    )
                    NavigationLink(value: LedgerRoute.evidence(.part(name, of: report.cycle, match))) {
                        BarRow(
                            name: name, figure: part.total.figure, icon: part.category?.outline ?? "circle.dashed",
                            tint: SpendingCategory.tint(of: part.category?.id),
                            part: part.total.confirmed, whole: report.categories.first?.total.confirmed ?? .zero
                        )
                    }
                }
            }
            HomeSection("Latest") {
                ForEach(report.payments.prefix(5)) { row in
                    NavigationLink(value: LedgerRoute.entry(row.id)) { EntryRowView(row: row, showsDate: true) }
                }
            }
        }
    }

    private func load() async {
        guard let store = model.store else { return }
        do {
            report = try await store.cardReport(for: accountID, now: model.now, calendar: model.calendar)
        } catch LedgerError.accountNotFound {
            // Deleted, or the ledger was switched.
            dismiss()
        } catch {
            model.report(error)
        }
    }
}

/// A bill and whether it is paid. Opens for changes.
private struct BillRow: View {
    var status: BillStatus
    var edit: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(action: edit) {
            FigureRow(
                name: status.isPaid ? "Due \(status.bill.dueAt.bankDay)" : status.due(now: model.now),
                figure: status.isPaid ? "\(status.bill.total.formatted()), paid" : status.bill.total.formatted()
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Changes the bill")
        .accessibilityIdentifier("bill")
    }
}

/// Something to do, laid out like the rows around it.
private struct ActionLabel: View {
    var title: String
    var symbol: String

    init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: Space.small) {
            IconSlot(symbol, alignment: .leading)
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }
}
