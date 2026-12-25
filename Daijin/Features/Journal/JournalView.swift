import DaijinCore
import SwiftUI

/// This month's visits, newest first: the photo when there is one, and two
/// lines under it. The grid, the viewer and the recap come with a later step.
struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var month: Month?

    /// What one load found. Replaced as a whole, so a visit never stands beside
    /// another ledger's amount.
    private struct Month {
        var title: String
        var rows: [JournalRow] = []
        var payments: [Visit.ID: VisitPayment] = [:]
        /// Nothing this month, but the journal isn't empty.
        var hasEarlier = false
    }

    private struct LoadKey: Equatable {
        var journal: Int
        var ledger: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let month, !month.rows.isEmpty || month.hasEarlier {
                    LazyVStack(alignment: .leading, spacing: Space.extraLarge) {
                        Text(month.title)
                            .type(.display)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("journal-month")
                        if month.rows.isEmpty {
                            Text("No visits this month").foregroundStyle(Color.secondaryInk)
                        }
                        ForEach(month.rows) { row in
                            VisitView(row: row, payment: month.payments[row.id])
                        }
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.small)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.ground)
            .overlay {
                if let month, month.rows.isEmpty, !month.hasEarlier {
                    VStack(spacing: Space.medium) {
                        CatView(pose: .sit).frame(width: 132)
                        Text("No visits yet").foregroundStyle(Color.secondaryInk)
                    }
                    .accessibilityIdentifier("journal-empty")
                }
            }
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            // The month is the heading.
            .toolbar(removing: .title)
            .marksSample(model.isDemo)
            .task(id: LoadKey(journal: model.journalRevision, ledger: model.revision)) { await load() }
        }
    }

    private func load() async {
        guard let journal = model.journal, let ledger = model.store else { return }
        do {
            // The sample lives in its own time, so "this month" is the ledger's.
            let now = model.now
            let rows = try await journal.journal(monthContaining: now, calendar: model.calendar).flatMap(\.rows)
            var loaded = Month(title: SpendingPeriod(.month, containing: now, calendar: model.calendar).title, rows: rows)
            // Two files, two questions: the journal names the visits, the ledger says what they cost.
            loaded.payments = try await ledger.visitPayments(for: rows.map(\.id))
            if rows.isEmpty { loaded.hasEarlier = try await !journal.visits().isEmpty }
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            month = loaded
        } catch is CancellationError {
            return
        } catch {
            model.problem = "The journal couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}

/// One visit: the photo, then place and time, then what was had, where, and
/// the amount last.
private struct VisitView: View {
    var row: JournalRow
    var payment: VisitPayment?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            if let moment = row.visit.moment { MomentPhoto(moment: moment, place: name) }
            VStack(alignment: .leading, spacing: 0) {
                let line = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
                line {
                    Text(name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.visit.startedAt.stamp).type(.sub).fixedSize()
                }
                if !detail.isEmpty { Text(detail).type(.sub).monospacedDigit() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("visit")
        }
    }

    private var name: String { row.place?.name ?? "Place not known" }

    private var detail: String {
        [row.visit.note, row.place?.neighbourhood ?? "", amount ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Whole rupees, and only what the ledger counts or still awaits.
    private var amount: String? { payment?.besideAPhoto }
}
