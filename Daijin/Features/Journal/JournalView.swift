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
    private var amount: String? {
        guard let spent = payment?.spent else { return nil }
        if spent.confirmed.minorUnits > 0 { return spent.confirmed.wholeRupees }
        return spent.awaiting.minorUnits > 0 ? "\(spent.awaiting.wholeRupees) awaiting" : nil
    }
}

/// A visit's photo: upright 3:4 with nothing drawn on it.
struct MomentPhoto: View {
    var moment: Moment
    var place: String
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?
    @State private var side: CGFloat = 0

    private struct LoadKey: Equatable {
        var name: String
        var side: CGFloat
    }

    var body: some View {
        Color.surfaceRaised
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let image = image ?? model.moments.remembered(moment.fileName, side: side) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { side = $0 }
            .task(id: LoadKey(name: moment.fileName, side: side)) {
                guard side > 0 else { return }
                image = await model.moments.photo(of: moment, side: side)
            }
            .accessibilityElement()
            .accessibilityLabel("Photo, \(place)")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(image == nil ? "visit-photo-loading" : "visit-photo")
    }
}

extension Money {
    /// "₹240", rounded to the rupee. For beside a photo; never add these up.
    var wholeRupees: String { Money.inr(paise: (minorUnits + 50) / 100 * 100).formatted() }
}
