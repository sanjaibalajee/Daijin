import DaijinCore
import SwiftUI

/// A statement row beside the purchase it may be. It counts once this is answered.
struct StatementRowSheet: View {
    var question: StatementQuestion
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                if let match = question.match {
                    record(match.sources.map(\.title).formatted(.list(type: .and)), match.when) { EntryRowView(row: match, hasCaption: true) }
                }
                record("Statement", question.candidate.eventAt.bankDay) { PaymentRow(payment: question.candidate, hasCaption: true) }
                Gap()
                Group {
                    if question.match != nil {
                        Button("Same purchase", systemImage: "arrow.triangle.merge") { answer(isSame: true, "Matched to your statement") }
                            .accessibilityIdentifier("same-purchase")
                    }
                    Button(question.match == nil ? "Add it" : "Two separate purchases", systemImage: "square.on.square") {
                        answer(isSame: false, "Added from your statement")
                    }
                    .accessibilityIdentifier("separate-purchase")
                }
                .frame(minHeight: Row.height)
            }
            .navigationTitle(question.match == nil ? "Add this?" : question.isOtherAmount ? "Same purchase, new amount?" : "Same purchase?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private func record(_ source: String, _ when: String, @ViewBuilder row: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            row()
            Text("\(source), \(when)").type(.sub)
        }
        .padding(.vertical, Space.small)
    }

    private func answer(isSame: Bool, _ message: String) {
        let question = question
        Task {
            if await model.perform(message, { try await $0.answer(question, isSame: isSame) }) { flow.answered(or: dismiss) }
        }
    }
}

/// Money left the bank as the card was paid the same amount.
struct TransferDecisionSheet: View {
    var pair: ReviewItem.TransferPair
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow

    var body: some View {
        NavigationStack {
            Page {
                record(pair.bank)
                record(pair.card)
            }
            .navigationTitle("Did this pay your card?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
            }
            .bottomAction {
                VStack(spacing: Space.small) {
                    WideButton("Yes, it’s the card bill") { answer(true, "Not counted as spending") }
                    QuietButton("No") { answer(false, "Kept apart") }
                }
            }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private func record(_ row: EntryRow) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            EntryRowView(row: row, hasCaption: true)
            Text("\(row.account.fullName), \(row.when)").type(.sub)
        }
        .padding(.vertical, Space.small)
    }

    private func answer(_ paidCard: Bool, _ message: String) {
        let id = pair.link.id
        Task {
            if await model.perform(message, { try await $0.answerTransfer(id, paidCard: paidCard) }) { flow.answered(or: dismiss) }
        }
    }
}
