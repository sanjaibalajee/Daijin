import DaijinCore
import SwiftUI

/// Pages the Journal can push.
enum JournalRoute: Hashable {
    case visit(Visit.ID)
}

/// A month of visits, newest first, as a feed of photos or a grid of them.
/// The heading steps through earlier months and opens the month's recap.
struct JournalView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    /// A moment in the month shown. `nil` is the ledger's own now, so the
    /// Journal follows it into a new month.
    @State private var anchor: Date?
    @State private var month: JournalMonth?
    @State private var layout = JournalLayout.remembered
    @State private var path: [JournalRoute] = []
    @State private var viewing: PhotoViewing?
    @State private var recap: RecapRequest?
    /// The month shown, read for its recap as well, so that opens at once.
    @State private var ahead: RecapMonth?
    @State private var placing: UnplacedPayment?
    @Namespace private var photos

    private nonisolated struct Shown: Equatable {
        var period: SpendingPeriod
        var layout: JournalLayout
    }

    private struct LoadKey: Equatable {
        var journal: Int
        var ledger: Int
        var period: SpendingPeriod
    }

    /// The sample lives in its own time, so "this month" is the ledger's.
    private var period: SpendingPeriod { SpendingPeriod(.month, containing: anchor ?? model.now, calendar: model.calendar) }
    private var isCurrent: Bool { period.contains(model.now) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    heading
                    // Another month, or the other layout, comes in softly in its place.
                    if let month { content(month).fadesIn(on: Shown(period: month.period, layout: layout)) }
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.small)
                .padding(.bottom, Space.extraLarge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .followsPhotoViewer(viewing)
            .background(Color.ground)
            #if DEBUG
            .defaultScrollAnchor(JournalDebug.startsAtEnd ? .bottom : .top)
            #endif
            .overlay {
                if let month, month.isEmpty {
                    VStack(spacing: Space.medium) {
                        CatView(pose: .sit).frame(width: 132)
                        Text(month.isJournalEmpty ? "No visits yet" : "No visits this month")
                            .foregroundStyle(Color.secondaryInk)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Space.page)
                    .accessibilityIdentifier("journal-empty")
                }
            }
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            // The month is the heading.
            .toolbar(removing: .title)
            .toolbar { tools }
            .marksSample(model.isDemo)
            .navigationDestination(for: JournalRoute.self) { route in
                switch route {
                case .visit(let id): VisitPage(visitID: id)
                }
            }
            .task(id: LoadKey(journal: model.journalRevision, ledger: model.revision, period: period)) { await load() }
        }
        .photoViewer($viewing, in: photos)
        .recap($recap)
        .sheet(item: $placing) { item in
            PlacePicker(title: item.payment.merchantName, hint: item.payment.merchantName, startsTyping: false) { place in
                Task { await model.place(item.payment, at: place) }
            }
        }
        .visitUndoBar(isInFront: model.tab == .journal)
        .sensoryFeedback(Haptic.selection, trigger: period)
        .sensoryFeedback(Haptic.selection, trigger: layout)
    }

    // MARK: - Heading

    /// What is on screen. It changes with the rows, never ahead of them.
    private var shown: SpendingPeriod { month?.period ?? period }

    private var heading: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.small))
        return VStack(alignment: .leading, spacing: 0) {
            row {
                Text(shown.title)
                    .type(.display)
                    .shrinksToFit(.display)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture { openRecap() }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("journal-month")
                if canStep { steps }
            }
            if let month, !month.rows.isEmpty {
                Button { openRecap() } label: {
                    HStack(spacing: Space.half) {
                        Facts(month.counts)
                        Image(systemName: "chevron.right").font(TextRole.stamp.font).accessibilityHidden(true)
                    }
                    .type(.sub)
                    .frame(minHeight: Row.target, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens the month’s recap")
                .accessibilityIdentifier("journal-recap")
            }
        }
    }

    /// Nothing to step through in a journal nobody has written in yet.
    private var canStep: Bool { !isCurrent || month?.hasEarlier == true }

    private var steps: some View {
        HStack(spacing: 0) {
            Button("Earlier", systemImage: "chevron.left") { anchor = period.previous(model.calendar).interval.start }
                .disabled(month?.hasEarlier != true)
                .accessibilityIdentifier("journal-earlier")
            Button("Later", systemImage: "chevron.right") { show(period.next(model.calendar)) }
                .disabled(isCurrent)
                .accessibilityIdentifier("journal-later")
        }
        .buttonStyle(StepStyle())
        // The pair ends at the page's edge, where the photos do.
        .padding(.trailing, -Space.row)
    }

    @ToolbarContentBuilder
    private var tools: some ToolbarContent {
        if !isCurrent {
            ToolbarItem(placement: .topBarTrailing) {
                Button("This month") { anchor = nil }
                    .accessibilityIdentifier("journal-now")
            }
        }
        // Without a photo there is no grid to switch to.
        if let month, !month.photoRows.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    layout = layout == .feed ? .grid : .feed
                    JournalLayout.remembered = layout
                } label: {
                    Label(layout == .feed ? "Show as a grid" : "Show as a feed", systemImage: layout == .feed ? "square.grid.3x3" : "rectangle.grid.1x2")
                }
                .accessibilityIdentifier("journal-layout")
            }
        }
    }

    // MARK: - The month

    @ViewBuilder
    private func content(_ month: JournalMonth) -> some View {
        // A month without photos has rows and nothing for a grid.
        switch month.photoRows.isEmpty ? .feed : layout {
        case .feed:
            ForEach(Array(month.rows.enumerated()), id: \.element.id) { index, row in
                VisitCell(row: row, payment: month.payments[row.id], namespace: photos) {
                    viewing = PhotoViewing(photos: month.viewed, first: row.id)
                }
                .padding(.top, gap(above: index, in: month.rows))
            }
            unplaced(month)
        case .grid:
            grid(month)
        }
    }

    /// A photo keeps its distance. Rows without one stand closer together.
    private func gap(above index: Int, in rows: [JournalRow]) -> CGFloat {
        let hasPhoto = rows[index].visit.moment != nil
        // Rows of large text are several lines each and need more between them.
        let isLarge = typeSize.isAccessibilitySize
        guard index > 0 else { return hasPhoto || isLarge ? Space.small : Space.half }
        return hasPhoto || rows[index - 1].visit.moment != nil ? Space.large : isLarge ? Space.medium : Space.row
    }

    /// Three upright photos to a row, and nothing else.
    private func grid(_ month: JournalMonth) -> some View {
        let all = month.viewed
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
            ForEach(all) { photo in
                Button {
                    viewing = PhotoViewing(photos: all, first: photo.id)
                } label: {
                    MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                }
                .buttonStyle(.plain)
                .photoSource(photo.id, in: photos)
                .contextMenu {
                    Button("Open the visit", systemImage: "text.below.photo") { path.append(.visit(photo.id)) }
                }
                .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                .accessibilityHint("Opens the photo")
                .accessibilityIdentifier("journal-grid-photo")
            }
        }
        .padding(.top, Space.small)
    }

    /// Eating-out payments nobody placed yet, after the visits.
    @ViewBuilder
    private func unplaced(_ month: JournalMonth) -> some View {
        if !month.unplaced.isEmpty {
            Text("No place yet")
                .fontWeight(.semibold)
                .padding(.bottom, Space.half)
                .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
                .padding(.top, month.rows.isEmpty ? 0 : Space.small)
                .accessibilityAddTraits(.isHeader)
            ForEach(month.unplaced) { item in
                Button { placing = item } label: { UnplacedRow(item: item) }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("unplaced")
            }
        }
    }

    // MARK: - Doing

    private func show(_ next: SpendingPeriod) {
        anchor = next.contains(model.now) ? nil : next.interval.start
    }

    private func openRecap() {
        guard let month, !month.rows.isEmpty else { return }
        let start = month.period.interval.start
        recap = RecapRequest(month: start, ready: ahead.flatMap { $0.recap.interval.contains(start) ? $0 : nil })
    }

    private func load() async {
        guard let journal = model.journal, let ledger = model.store else { return }
        #if DEBUG
        // Asked for an earlier month: go there before anything shows.
        if !JournalDebug.isSpent, JournalDebug.monthsBack > 0, anchor == nil,
           let earlier = model.calendar.date(byAdding: .month, value: -JournalDebug.monthsBack, to: model.now) {
            anchor = SpendingPeriod(.month, containing: earlier, calendar: model.calendar).interval.start
            return
        }
        #endif
        do {
            let loaded = try await JournalMonth.load(period, journal: journal, ledger: ledger, calendar: model.calendar)
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            month = loaded
            #if DEBUG
            applyDebug(loaded)
            #endif
            guard !loaded.rows.isEmpty else { return }
            let recap = try? await RecapMonth.load(containing: loaded.period.interval.start, journal: journal, ledger: ledger, calendar: model.calendar)
            // Another ledger's month is never kept for this one.
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            ahead = recap
        } catch is CancellationError {
            return
        } catch {
            model.problem = "The journal couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    #if DEBUG
    private func applyDebug(_ month: JournalMonth) {
        guard !JournalDebug.isSpent else { return }
        JournalDebug.isSpent = true
        if let text = JournalDebug.visit,
           let row = month.rows.first(where: { $0.placeName.localizedStandardContains(text) || $0.visit.note.localizedStandardContains(text) }) {
            path = [.visit(row.id)]
        }
        switch JournalDebug.sheet {
        case "recap": openRecap()
        case "photo": if let first = month.viewed.first { viewing = PhotoViewing(photos: month.viewed, first: first.id) }
        case "unplaced": placing = month.unplaced.first
        default: break
        }
    }
    #endif
}

/// An arrow with room around it for a finger.
private struct StepStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .fontWeight(.medium)
            .foregroundStyle(.primary)
            .opacity(!isEnabled ? 0.25 : configuration.isPressed ? 0.5 : 1)
            .frame(minWidth: Row.target, minHeight: Row.target)
            .contentShape(.rect)
    }
}
