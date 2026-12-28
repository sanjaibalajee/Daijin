import DaijinCore
import SwiftUI

/// One payment: how much, the visit it paid for, what it was, and what says so.
struct EntryDetailView: View {
    var entryID: LedgerEntry.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var detail: EntryDetail?
    @State private var isEditing = false
    @State private var isCategorizing = false
    @State private var isSplitting = false
    /// The visit this paid for, when there is one.
    @State private var visit: PaidVisit?
    @State private var opened: VisitRef?
    /// What else was paid at this shop.
    @State private var shop: ShopHistory?

    private struct PaidVisit: Equatable {
        var visit: Visit
        var place: Place?
    }

    var body: some View {
        Page(rowsSetHeight: true) {
            if let detail {
                header(detail)
                if let visit { visitRow(visit) }
                facts(detail)
                if let shop { ShopHistoryRow(shop: shop, entryID: entryID, tint: CategoryIcon(row: detail.row).tint) }
                if !detail.observations.isEmpty || !detail.related.isEmpty {
                    Gap()
                    evidence(detail)
                    related(detail)
                }
                Gap()
                actions(detail)
            }
        }
        .fadesIn(once: detail != nil)
        .navigationTitle(detail?.row.entry.merchantName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { isEditing = true }
                    .disabled(detail == nil)
                    .accessibilityIdentifier("edit-entry")
            }
        }
        .ledgerBottomBar()
        .task(id: model.revision) { await load() }
        .task(id: model.journalRevision) { await loadVisit() }
        .visitSheet($opened)
        .sheet(isPresented: $isEditing) {
            if let detail { EntryEditor(mode: .edit(detail.row)) }
        }
        .sheet(isPresented: $isCategorizing) {
            if let detail { CategoryDecisionSheet(rows: [detail.row], suggestion: detail.row.category?.id) }
        }
    }

    // MARK: - Sections

    /// The amount and when, with the sticker of what it was.
    private func header(_ detail: EntryDetail) -> some View {
        let icon = CategoryIcon(row: detail.row)
        return HStack(alignment: .center, spacing: Space.medium) {
            VStack(alignment: .leading, spacing: 0) {
                HeroAmount(money: detail.row.entry.amount.magnitude)
                Text(detail.row.when).type(.sub)
                // Only worth a sentence when the amount isn't simply spending.
                if !detail.row.isCounted || detail.row.entry.kind == .refund {
                    Text(detail.row.explanation).foregroundStyle(Color.secondaryInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                TintedSymbol(symbol: icon.symbol, tint: icon.tint, isLarge: true).accessibilityHidden(true)
            }
        }
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail-amount")
    }

    /// The photo, the place and what was had. It opens the visit.
    private func visitRow(_ paid: PaidVisit) -> some View {
        Button { opened = VisitRef(id: paid.visit.id) } label: {
            HStack(spacing: Space.medium) {
                if let moment = paid.visit.moment {
                    MomentPhoto(moment: moment, place: paid.place?.name ?? "", radius: Radius.small).frame(width: 60, height: 80)
                } else {
                    IconSlot(paid.place?.category.symbol ?? "mappin")
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(paid.place?.name ?? "No place yet").fontWeight(.semibold)
                    Facts([paid.visit.note, paid.place?.neighbourhood]).type(.sub)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, Space.small)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the visit")
        .accessibilityIdentifier("entry-visit")
    }

    @ViewBuilder
    private func facts(_ detail: EntryDetail) -> some View {
        let entry = detail.row.entry
        if entry.kind.isCategorizable {
            Button {
                isCategorizing = true
            } label: {
                // Its sticker stands beside the amount, or here where large text has no room for that.
                HStack(spacing: Space.medium) {
                    FigureRow(name: "Category", figure: detail.row.category?.name ?? "Choose", symbol: "chevron.up.chevron.down")
                    if typeSize.isAccessibilitySize, let category = detail.row.category {
                        TintedSymbol(symbol: category.outline, tint: category.tint).accessibilityHidden(true)
                    }
                }
            }
            .foregroundStyle(.primary)
            .accessibilityHint(categoryReason(detail) ?? "")
            .accessibilityIdentifier("change-category")
        }
        fact("Account", detail.row.account.fullName)
        if let counterpart = detail.row.counterpart {
            fact(entry.amountMinor < 0 ? "To" : "From", counterpart.fullName)
        }
        fact("Paid with", entry.paymentMethod.title(on: detail.row.account.kind))
        if !entry.note.isEmpty { fact("Note", entry.note) }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        FigureRow(name: title, figure: value).accessibilityElement(children: .combine)
    }

    /// Every message behind this payment. Where there are two, they can be two payments.
    @ViewBuilder
    private func evidence(_ detail: EntryDetail) -> some View {
        ForEach(detail.observations) { observation in
            EvidenceRow(observation: observation, amount: detail.row.entry.amount)
                .swipeActions {
                    if canSplit(detail) { splitButton(observation) }
                }
                .contextMenu {
                    if canSplit(detail) { splitButton(observation) }
                }
                .accessibilityActions {
                    if canSplit(detail) { splitButton(observation) }
                }
        }
        if canSplit(detail) {
            Button("These are two payments", systemImage: "arrow.triangle.branch") { isSplitting = true }
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("split-entry")
                .confirmationDialog("Which one is a payment of its own?", isPresented: $isSplitting, titleVisibility: .visible) {
                    ForEach(detail.observations) { observation in
                        Button("\(observation.source.title), \(observation.amount.magnitude.formatted())") { split(observation) }
                    }
                }
        }
    }

    private func splitButton(_ observation: PaymentObservation) -> some View {
        Button("Separate", systemImage: "arrow.triangle.branch") { split(observation) }.tint(.gray)
    }

    private func split(_ observation: PaymentObservation) {
        Task {
            await model.perform("Now two payments") { store in
                try await store.split(observation.id).undo
            }
        }
    }

    private func related(_ detail: EntryDetail) -> some View {
        ForEach(detail.related) { related in
            NavigationLink(value: LedgerRoute.entry(related.row.id)) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(title(for: related, in: detail))
                        .type(.sub)
                    EntryRowView(row: related.row, showsDate: true, hasCaption: true)
                }
                .padding(.vertical, Space.small)
                .frame(minHeight: Row.height)
            }
            .navigationLinkIndicatorVisibility(.hidden)
        }
    }

    /// Confirming is the one thing worth a button of its own. What it was is one row,
    /// with only the answers that are possible behind it.
    @ViewBuilder
    private func actions(_ detail: EntryDetail) -> some View {
        let entry = detail.row.entry
        if entry.lifecycle == .provisional {
            Button { perform("Confirmed") { try await $0.confirm(entry.id) } } label: { WideLabel("Yes, count it") }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .padding(.vertical, Space.small)
                .accessibilityIdentifier("confirm-entry")
        }
        let answers = Answer.allCases.filter { $0.isOffered(for: detail.row) }
        if !answers.isEmpty {
            Menu {
                ForEach(answers, id: \.self) { answer in
                    Button(answer.title, systemImage: answer.symbol) { settle(entry.id, as: answer) }
                }
            } label: {
                FigureRow(name: "What was this?", figure: detail.row.whatItWas, symbol: "chevron.up.chevron.down")
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("what-was-this")
        }
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            .foregroundStyle(.red)
            .frame(minHeight: Row.height)
            .accessibilityIdentifier("delete-entry")
    }

    /// What a payment can turn out to be.
    private enum Answer: CaseIterable {
        case spending, ownTransfer, cardBill, moneyIn, refund

        var title: String {
            switch self {
            case .spending: "Spending"
            case .ownTransfer: "Moved between my accounts"
            case .cardBill: "Card bill"
            case .moneyIn: "Money in"
            case .refund: "Refund"
            }
        }

        var symbol: String {
            switch self {
            case .spending: "bag"
            case .ownTransfer: "arrow.left.arrow.right"
            case .cardBill: "creditcard"
            case .moneyIn: "arrow.down.left"
            case .refund: "arrow.uturn.backward"
            }
        }

        /// Never what it already is, nor what its account can't have.
        func isOffered(for row: EntryRow) -> Bool {
            let kind = row.entry.kind
            return switch self {
            case .spending: kind == .unresolved || kind.isMovement && row.canBecome(.purchase)
            case .ownTransfer: [.unresolved, .purchase, .income, .refund].contains(kind) && row.canBecome(.ownTransfer)
            // A statement can call a card payment a credit, and the other way round.
            case .cardBill: [.refund, .unresolved, .purchase].contains(kind) && row.canBecome(.cardRepayment)
            case .moneyIn: [.ownTransfer, .refund, .unresolved].contains(kind) && row.canBecome(.income)
            case .refund: [.cardRepayment, .income, .unresolved].contains(kind) && row.canBecome(.refund)
            }
        }
    }

    private func settle(_ id: LedgerEntry.ID, as answer: Answer) {
        switch answer {
        case .spending: perform("Counted as spending") { try await $0.markAsSpending(id, categoryID: nil) }
        case .ownTransfer: perform("Moved between your accounts") { try await $0.markAsOwnTransfer(id) }
        case .cardBill: perform("Marked as a card bill") { try await $0.markAsCardBill(id) }
        case .moneyIn: perform("Marked as money in") { try await $0.markAsMoneyIn(id) }
        case .refund: perform("Marked as a refund") { try await $0.markAsRefund(id) }
        }
    }

    private func perform(_ done: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerChange) {
        Task { await model.perform(done) { try await change($0).undo } }
    }

    // MARK: - Wording

    private func canSplit(_ detail: EntryDetail) -> Bool {
        detail.observations.count > 1 && detail.row.entry.kind.isCategorizable
    }

    private func categoryReason(_ detail: EntryDetail) -> String? {
        switch detail.row.entry.categorySource {
        case .explicit?: "You chose this"
        case .rule?: "Remembered for this shop"
        case .alias?: "Known shop"
        case nil: nil
        }
    }

    private func title(for related: EntryDetail.Related, in detail: EntryDetail) -> String {
        switch related.link.kind {
        case .transferCounterpart: "Other side"
        case .possibleDuplicate: "Same payment?"
        case .possibleTransfer: "Card bill?"
        case .refundOf: related.link.fromEntryID == detail.row.id ? "Refund for" : "Refunded by"
        }
    }

    // MARK: - Work

    private func load() async {
        guard let store = model.store else { return }
        do {
            let found = try await store.detail(for: entryID)
            detail = found
            shop = await ShopHistory(of: found.row, in: store)
        } catch LedgerError.entryNotFound {
            // Merged, deleted or undone elsewhere.
            dismiss()
        } catch {
            model.problem = "This payment couldn’t be loaded. Go back and try again."
        }
    }

    private func loadVisit() async {
        guard let store = model.store, let journal = model.journal else { return }
        guard let link = try? await store.visitLinks(of: entryID).first,
              let found = try? await journal.visit(link.visitID), !found.isDeleted else { return visit = nil }
        var place: Place?
        if let id = found.placeID { place = try? await journal.place(id) }
        visit = PaidVisit(visit: found, place: place)
    }

    private func delete() {
        guard let row = detail?.row else { return }
        Task {
            await model.perform("Deleted \(row.entry.merchantName)") { store in
                try await store.delete(row.id).undo
            }
        }
    }
}

/// Every payment counted at one shop, oldest first.
private struct ShopHistory: Equatable {
    var name: String
    var filter: LedgerFilter
    var total: Money
    var payments: [EntryRow]

    /// `nil` for the only payment there, and for what isn't spending at a shop.
    init?(of row: EntryRow, in store: LedgerStore) async {
        let key = row.entry.merchantKey
        guard row.entry.kind.isCategorizable, !key.isEmpty else { return nil }
        let filter = LedgerFilter(merchantKey: key)
        // The sum comes from the query every other total uses, so the page behind it agrees.
        guard let total = try? await store.spending(matching: filter).confirmed,
              let rows = try? await store.confirmedRows(matching: filter) else { return nil }
        let payments = rows.filter { $0.entry.amount.isNegative }.sorted { $0.entry.occurredAt < $1.entry.occurredAt }
        guard payments.count > 1 else { return nil }
        self.name = row.entry.merchantName
        self.filter = filter
        self.total = total
        self.payments = payments
    }
}

/// How often and how much at this shop, and where this payment stands among the
/// others. It opens all of them.
private struct ShopHistoryRow: View {
    var shop: ShopHistory
    var entryID: LedgerEntry.ID
    var tint: Tint

    private static let most = 14
    private static let height: CGFloat = 44

    var body: some View {
        let shown = Array(shop.payments.suffix(Self.most))
        let largest = shown.map(\.entry.amount.magnitude.minorUnits).max() ?? 1
        NavigationLink(value: LedgerRoute.evidence(.spent(shop.name, shop.filter))) {
            VStack(alignment: .leading, spacing: Space.small) {
                FigureRow(name: "\(shop.payments.count) times here", figure: shop.total.wholeRupees)
                HStack(alignment: .bottom, spacing: Space.half) {
                    ForEach(shown) { row in
                        let share = CGFloat(row.entry.amount.magnitude.minorUnits) / CGFloat(max(largest, 1))
                        RoundedRectangle(cornerRadius: Radius.bar)
                            .fill(tint.color.opacity(row.id == entryID ? 1 : 0.3))
                            .frame(maxWidth: 22)
                            .frame(height: max(Radius.bar * 2, Self.height * share))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .bottomLeading)
                .padding(.bottom, Space.small)
                .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Shows every payment at \(shop.name)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("shop-history")
    }

    /// The bars, in words and real figures.
    private var spoken: String {
        let amounts = shop.payments.map(\.entry.amount.magnitude)
        let least = amounts.min { $0.minorUnits < $1.minorUnits }, most = amounts.max { $0.minorUnits < $1.minorUnits }
        var text = "\(shop.payments.count) times at \(shop.name), \(shop.total.formatted()) in all"
        if let least, let most, least != most { text += ", between \(least.formatted()) and \(most.formatted())" }
        return text
    }
}

private struct EvidenceRow: View {
    var observation: PaymentObservation
    /// What the payment counts as.
    var amount: Money

    var body: some View {
        FigureRow(
            name: observation.source.title,
            figure: observation.amount == amount ? date : "\(observation.amount.magnitude.formatted()), \(date)"
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint(observation.matchReason ?? "")
    }

    /// A statement is about the day the payment was posted.
    private var date: String { observation.source == .statement ? observation.eventAt.bankDay : observation.receivedAt.stamp }
}

extension EntryRow {
    /// One word for what it is now.
    var whatItWas: String {
        switch entry.kind {
        case .purchase: "Spending"
        case .fee: "A fee"
        case .refund: "Refund"
        case .cardRepayment: "Card bill"
        case .ownTransfer: "Between my accounts"
        case .income: "Money in"
        case .unresolved: "Choose"
        }
    }

    /// A few words on how this entry affects the spending total.
    var explanation: String {
        switch (entry.lifecycle, entry.kind) {
        case (.failed, _): "Failed, not counted"
        case (.scheduled, _): "Upcoming, not counted yet"
        case (_, .cardRepayment): "Card bill, not spending"
        case (_, .ownTransfer): "Moved between your accounts, not spending"
        case (_, .income): "Money in"
        case (_, .unresolved): "Spending or transfer?"
        case (.provisional, .refund): "Refund on its way"
        case (.provisional, _): "Not counted yet"
        case (_, .refund): "Refund"
        case (.posted, _): "On your statement"
        case (.confirmed, _): "Counted"
        }
    }
}
