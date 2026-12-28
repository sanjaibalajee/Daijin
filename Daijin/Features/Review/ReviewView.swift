import DaijinCore
import SwiftUI

/// What needs a look. Opens from the first row of Money. The first question that one
/// tap can settle has its answers under it; the button goes through all of them.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var run: Run?

    private struct Run: Identifiable {
        let id = UUID()
        var steps: [ReviewRun.Step]
    }

    var body: some View {
        Page {
            if people.count >= Self.several {
                Button { start(with: "people") } label: {
                    ReviewLine(
                        symbol: "person.2", tint: .sea, title: "\(people.count) payments to people",
                        question: "Spending, or between your own accounts?", figure: total(people)
                    )
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("people")
            }
            ForEach(items) { item in
                Button { start(with: item.id) } label: { ReviewRow(item: item) }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("review-item")
                if item.id == openID { QuickAnswer(item: item).id("answer:\(item.id)") }
            }
        }
        .motion(Motion.quick, value: model.reviewItems)
        .overlay {
            if model.reviewItems.isEmpty {
                CatNote("All sorted", CatMotion.Clip.dance)
            }
        }
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if steps.count > 1 { GoThrough { start() } }
        }
        .ledgerBottomBar()
        .sheet(item: $run) { ReviewRun(steps: $0.steps) }
    }

    /// The question that stands open. In large text its answers would push the
    /// others off the page.
    private var openID: String? {
        typeSize.isAccessibilitySize ? nil : items.first(where: QuickAnswer.canSettle)?.id
    }

    /// All questions, beginning with the one that was tapped.
    private func start(with id: String? = nil) {
        let steps = steps, first = steps.firstIndex { $0.id == id } ?? 0
        run = Run(steps: Array(steps[first...]) + steps[..<first])
    }

    private var steps: [ReviewRun.Step] {
        (people.count >= Self.several ? [ReviewRun.Step.people] : []) + items.map { ReviewRun.Step.item($0) }
    }
}

/// The question a row of Review asks.
struct ReviewDecision: View {
    var item: ReviewItem

    var body: some View {
        switch item {
        case .unknownMerchant(let group):
            CategoryDecisionSheet(rows: group.rows, suggestion: group.suggestedCategoryID, isQuestion: true)
        case .unidentifiedPayment(let row):
            PaymentDecisionSheet(row: row)
        case .possibleDuplicate(let pair):
            DuplicateDecisionSheet(pair: pair)
        case .alertsToCheck, .unmatchedTaps:
            AlertsDecisionSheet(item: item)
        case .declined(let row):
            DeclineDecisionSheet(row: row)
        case .draft(let draft):
            DraftDecisionSheet(draft: draft)
        case .unknownAccount(let group):
            AccountDecisionSheet(group: group)
        case .statementRow(let question):
            StatementRowSheet(question: question)
        case .possibleTransfer(let pair):
            TransferDecisionSheet(pair: pair)
        case .cardBill(let proposal):
            BillEditor(subject: .proposal(proposal))
        case .cardLimit(let proposal):
            CreditLimitEditor(subject: .proposal(proposal))
        }
    }
}

extension ReviewView {
    /// From here on, one question about all of them beats one about each.
    private static let several = 3

    private var people: [EntryRow] { model.reviewItems.unidentifiedPayments }

    private var items: [ReviewItem] {
        let together = Set(people.count < Self.several ? [] : people.map(\.id))
        return model.reviewItems.filter {
            if case .unidentifiedPayment(let row) = $0 { !together.contains(row.id) } else { true }
        }
    }

    private func total(_ rows: [EntryRow]) -> Money? { try? Money.sum(rows.map(\.entry.amount.magnitude)) }
}

extension [ReviewItem] {
    /// Payments that are either spending or a transfer, newest first.
    var unidentifiedPayments: [EntryRow] {
        compactMap { if case .unidentifiedPayment(let row) = $0, row.entry.amount.currencyCode == Money.zero.currencyCode { row } else { nil } }
            .sorted { $0.entry.occurredAt > $1.entry.occurredAt }
    }
}

/// The answers to one question, right under it. They do what the first tap in its
/// sheet does, and Undo takes them back.
private struct QuickAnswer: View {
    var item: ReviewItem
    @Environment(AppModel.self) private var model
    @State private var chosen: SpendingCategory.ID?
    @State private var isSaving = false

    /// Whether one tap is a whole answer. Several payments of a shop that can't be
    /// remembered need one each.
    static func canSettle(_ item: ReviewItem) -> Bool {
        switch item {
        case .unknownMerchant(let group): group.canBeRemembered || group.rows.count == 1
        case .unidentifiedPayment, .possibleDuplicate: true
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            switch item {
            case .unknownMerchant(let group):
                stickers(suggestion: group.suggestedCategoryID) { file(group, as: $0) }
            case .unidentifiedPayment(let row):
                stickers(suggestion: nil) { spend(row, on: $0) }
                Button("Moved between my accounts", systemImage: "arrow.left.arrow.right") {
                    let id = row.id
                    settle("\(row.entry.merchantName) is between your accounts") { try await $0.markAsOwnTransfer(id).undo }
                }
                .buttonStyle(.quietCapsule(.sea))
                .accessibilityIdentifier("quick-own-transfer")
            case .possibleDuplicate(let pair):
                let id = pair.link.id
                HStack(spacing: Space.small) {
                    Button("Same purchase") { settle("Merged into one purchase") { try await $0.mergeDuplicate(id).undo } }
                        .accessibilityIdentifier("quick-merge")
                    Button("Two purchases") { settle("Kept as two purchases") { try await $0.keepBoth(id).undo } }
                        .accessibilityIdentifier("quick-keep-both")
                }
                .buttonStyle(.quietCapsule(.iris))
            default: EmptyView()
            }
        }
        .padding(.top, Space.small)
        .padding(.bottom, Space.large)
        .allowsHitTesting(!isSaving)
        .sensoryFeedback(Haptic.selection, trigger: chosen)
    }

    /// Every category on one line: the guess, then what is used most, then the rest.
    private func stickers(suggestion: SpendingCategory.ID?, choose: @escaping (SpendingCategory) -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.small) {
                ForEach(ordered(suggestion)) { category in
                    Button {
                        chosen = category.id
                        choose(category)
                    } label: {
                        CategorySticker(category: category, isSelected: chosen == category.id, isSuggested: suggestion == category.id)
                            .frame(width: 80)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(category.name)
                    .accessibilityHint(suggestion == category.id ? "Suggested" : "")
                    .accessibilityIdentifier("quick-category")
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.horizontal, -Space.page)
    }

    private func ordered(_ suggestion: SpendingCategory.ID?) -> [SpendingCategory] {
        let used = [suggestion].compactMap(\.self) + (model.report?.categories.compactMap { $0.category?.id } ?? [])
        let first = used.reduce(into: [SpendingCategory]()) { found, id in
            guard !found.contains(where: { $0.id == id }), let category = model.categories.first(where: { $0.id == id }) else { return }
            found.append(category)
        }
        return first + model.categories.filter { category in !first.contains { $0.id == category.id } }
    }

    private func file(_ group: ReviewItem.UnknownMerchant, as category: SpendingCategory) {
        guard let id = group.rows.first?.id else { return }
        let categoryID = category.id
        let scope = group.canBeRemembered ? CategoryScope.rememberForMerchant : .justThisOne
        settle(group.canBeRemembered ? "Always \(category.name) for \(group.name) now" : "\(group.name) is \(category.name)") {
            try await $0.categorize(id, as: categoryID, scope: scope).undo
        }
    }

    /// Only this payment: "always" is offered in the sheet, where it can be read first.
    private func spend(_ row: EntryRow, on category: SpendingCategory) {
        let id = row.id, categoryID = category.id
        settle("\(row.entry.merchantName) is \(category.name)") { try await $0.markAsSpending(id, categoryID: categoryID).undo }
    }

    private func settle(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            if await !model.perform(message, { try await change($0) }) { chosen = nil }
            isSaving = false
        }
    }
}

/// The way through all of them, with the cat looking over it. What scrolls shows
/// beside the cat and never behind the button.
private struct GoThrough: View {
    var start: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let catWidth: CGFloat = 64

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if !typeSize.isAccessibilitySize {
                CatView(pose: .peek)
                    .frame(width: Self.catWidth)
                    .padding(.trailing, Space.page + Space.large)
                    .padding(.bottom, -Self.catWidth * CatView.pawShare - Space.small)
                    .zIndex(1)
            }
            WideButton("Go through them", action: start)
                .accessibilityIdentifier("review-start")
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: .infinity)
                .background(Color.ground)
        }
    }
}

private struct ReviewLine: View {
    var symbol: String
    var tint: Tint
    var title: String
    /// What Daijin wants to know about it.
    var question: String
    /// `nil` when nobody knows how much.
    var figure: Money?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        // In large text the amount goes under the words, never under the icon.
        let words = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        HStack(alignment: isLarge ? .top : .center, spacing: Space.medium) {
            IconSlot(symbol, tint: tint)
            words {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                    Text(question).type(.sub)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let figure {
                    AmountText(money: figure).foregroundStyle(Color.secondaryInk)
                } else {
                    Text("No amount").foregroundStyle(Color.secondaryInk)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : Space.small)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct ReviewRow: View {
    var item: ReviewItem

    var body: some View {
        ReviewLine(symbol: symbol, tint: tint, title: title, question: question, figure: item.isMissingAmount ? nil : item.figure)
    }

    private var tint: Tint {
        switch item {
        case .unknownMerchant: .rose
        case .unidentifiedPayment, .possibleTransfer: .sea
        case .possibleDuplicate, .statementRow: .iris
        case .cardBill, .cardLimit, .unknownAccount: .leaf
        case .alertsToCheck, .unmatchedTaps, .draft, .declined: .honey
        }
    }

    private var symbol: String {
        switch item {
        case .unknownMerchant: "storefront"
        case .unidentifiedPayment: "person"
        case .possibleDuplicate: "square.on.square"
        case .alertsToCheck(let group): StatementLayout(version: group.parserVersion) != nil ? "doc.text" : group.symbol
        case .statementRow: "doc.text"
        case .possibleTransfer: "arrow.left.arrow.right"
        case .unknownAccount, .cardLimit: "creditcard"
        case .cardBill: "calendar"
        case .draft(let draft): draft.source.symbol
        case .unmatchedTaps, .declined: "wave.3.right"
        }
    }

    private var title: String {
        switch item {
        case .unknownMerchant(let group): group.name
        case .unidentifiedPayment(let row): row.entry.merchantName
        case .possibleDuplicate(let pair): "\(pair.kept.entry.merchantName), twice?"
        case .alertsToCheck(let group): group.title
        case .unknownAccount(let group): group.hint.title
        case .declined(let row): row.entry.merchantName
        case .statementRow(let question): question.candidate.merchantText
        case .possibleTransfer(let pair): pair.bank.entry.merchantName
        case .cardBill(let proposal): "\(proposal.name), due \(proposal.bill.dueAt.bankDay)"
        case .cardLimit(let proposal): proposal.title
        case .draft(let draft): draft.merchantText.isEmpty ? draft.source.unclearTitle : draft.merchantText
        case .unmatchedTaps(let group): group.rows.count == 1 ? group.rows[0].entry.merchantName : "Apple Pay taps"
        }
    }

    private var question: String {
        switch item {
        case .unknownMerchant(let group):
            group.rows.count == 1 ? "What was it for?" : "What are these \(group.rows.count) for?"
        case .unidentifiedPayment: "Spending, or between your own accounts?"
        case .possibleDuplicate: "The same amount twice, close together"
        case .alertsToCheck(let group):
            group.rows.count == 1 ? "Did Daijin read this right?" : "Did Daijin read these \(group.rows.count) right?"
        case .draft: "How much was it?"
        case .declined: "Your bank says it didn’t go through"
        case .statementRow: "From your statement. Do you have it already?"
        case .possibleTransfer: "Did this pay your card?"
        case .cardBill: "Your bank emailed this bill. Save it?"
        case .cardLimit(let proposal): proposal.current == nil ? "Your bank wrote this limit. Save it?" : "Your bank wrote another limit"
        case .unmatchedTaps(let group):
            group.rows.count == 1 ? "No bank has confirmed this tap" : "No bank has confirmed these \(group.rows.count) taps"
        case .unknownAccount(let group):
            group.payments.count == 1 ? "Which account is this?" : "Which account are these \(group.payments.count) from?"
        }
    }
}
