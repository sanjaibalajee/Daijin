import DaijinCore
import SwiftUI

/// "Which payment was this?" The payments around the visit's time, the one it
/// has now among them, and a way to say there is none. What is picked here is
/// the user's word: `JournalKeeper` keeps it and never looks for another.
struct PaymentPicker: View {
    var visitID: Visit.ID
    /// The payment the visit stands on now, if any.
    var current: LedgerEntry.ID?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var candidates: [VisitCandidate]?
    @State private var hasFailed = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Page {
                ForEach(candidates ?? []) { candidate in
                    Button { pick(candidate) } label: {
                        CandidateRow(candidate: candidate, isCurrent: candidate.entryID == current)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("payment-candidate")
                }
                if current != nil, candidates != nil {
                    Button { remove() } label: { ActionRow(symbol: "minus.circle", title: "No payment") }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Takes the payment off this visit")
                        .accessibilityIdentifier("payment-none")
                }
            }
            .disabled(isSaving)
            .overlay {
                if candidates?.isEmpty == true, current == nil {
                    CatNote("No payments around then", .wallet)
                        .accessibilityIdentifier("payment-empty")
                }
            }
            .showsFailure($hasFailed, isBlank: candidates == nil) { await load() }
            .navigationTitle("Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("payment-close")
                }
            }
            .task { await load() }
        }
        .lockedByMoney()
        // Half a screen of large words is one payment.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentsProblems()
    }

    private func load() async {
        guard let journal = app.journal, let ledger = app.store else { return }
        do {
            // Newest first, like every list of payments.
            candidates = try await JournalKeeper.paymentsThatMayBelong(to: visitID, journal: journal, ledger: ledger).reversed()
        } catch {
            hasFailed = app.couldNotLoad("The payments", isBlank: candidates == nil)
        }
    }

    private func pick(_ candidate: VisitCandidate) {
        guard candidate.entryID != current else { return dismiss() }
        isSaving = true
        Task {
            let saved = await app.linkPayment(candidate.entryID, to: visitID)
            isSaving = false
            if saved { dismiss() }
        }
    }

    private func remove() {
        isSaving = true
        Task {
            let saved = await app.unlinkPayment(from: visitID)
            isSaving = false
            if saved { dismiss() }
        }
    }
}

/// One payment to pick: a check when it is the visit's now, the shop with when
/// under it, and the exact amount, since two bills on one evening differ by it.
private struct CandidateRow: View {
    var candidate: VisitCandidate
    var isCurrent: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot { Image(systemName: "checkmark").opacity(isCurrent ? 1 : 0) }
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(candidate.merchantName).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    Text(when).type(.sub)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(amount.formatted()).monospacedDigit().foregroundStyle(Color.secondaryInk).fixedSize()
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : Space.small)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCurrent ? "This visit’s payment" : "")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// A payment known only by its day says the day. One another visit stands
    /// on says so, because picking it takes it from there.
    private var when: String {
        let time = candidate.isTimeExact
            ? candidate.occurredAt.stamp
            : candidate.occurredAt.formatted(.dateTime.day().month(.abbreviated))
        return candidate.linkedVisitID != nil && !isCurrent ? "\(time) · on another visit" : time
    }

    /// What it adds to spending, or what it will once the bank confirms it.
    private var amount: Money {
        candidate.spent.confirmed.minorUnits > 0 ? candidate.spent.confirmed : candidate.spent.awaiting
    }
}
