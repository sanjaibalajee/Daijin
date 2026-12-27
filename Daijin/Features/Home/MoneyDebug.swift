#if DEBUG
import DaijinCore
import SwiftUI

/// Debug launch argument for looking at a Money page without tapping there, with
/// `-startTab money`: `-moneyPage entry`, `card`, `categories`, `merchants`, `history`, `more` or `day`,
/// or a sheet: `limit`, `budget`, `add`, `edit`, `paste`, `bill`, `cardlimit`, and
/// `decision` with `-moneyItem 2` (which question of Review, from 0).
struct MoneyDebugPages: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var sheet: String?
    private static var isSpent = false

    private static var page: String? { UserDefaults.standard.string(forKey: "moneyPage") }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.report?.period, initial: true) { open() }
            .sheet(isPresented: Binding { sheet != nil } set: { if !$0 { sheet = nil } }) { sheetPage }
    }

    private func open() {
        guard let report = model.report, let page = Self.page, !Self.isSpent else { return }
        Self.isSpent = true
        let route: LedgerRoute? = switch page {
        case "entry": report.recent.first.map { .entry($0.id) }
        case "card": model.cards.first.map { .card($0.id) }
        case "categories": .categories(report.period)
        case "merchants": .merchants(report.period)
        case "history": .history(report.period)
        case "more": .more(report.period)
        case "day": .evidence(.day(model.calendar.dateInterval(of: .day, for: model.now) ?? report.period.interval))
        case "decision": .review
        default: nil
        }
        if let route { model.moneyPath = [route] }
        if route == nil || route == .review { sheet = page }
    }

    @ViewBuilder
    private var sheetPage: some View {
        switch sheet {
        case "limit": LimitEditor()
        case "budget": BudgetEditor()
        case "add": EntryEditor(mode: .add)
        case "edit": if let row = model.report?.recent.first { EntryEditor(mode: .edit(row)) }
        case "paste": PasteSheet()
        case "bill": if let card = model.cards.first { BillEditor(subject: card.bill.map { .saved($0) } ?? .new(card.id)) }
        case "cardlimit": if let card = model.cards.first { CreditLimitEditor(subject: .card(card)) }
        case "decision":
            let items = model.reviewItems, asked = UserDefaults.standard.integer(forKey: "moneyItem")
            if items.indices.contains(asked) { ReviewDecision(item: items[asked]) }
        default: EmptyView()
        }
    }
}
#endif
