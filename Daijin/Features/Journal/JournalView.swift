import DaijinCore
import SwiftUI

/// Pages the Journal can push.
enum JournalRoute: Hashable {
    case visit(Visit.ID)
    /// Photos that were kept without a place.
    case lost
    /// With these words typed already, or none.
    case search(String)
    /// Everywhere the user has been.
    case cities
    case trip(Trip.ID)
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
    @State private var placing: WaitingPayment?
    @State private var sharing: VisitRef?
    @State private var week: WeekRequest?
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
            .clearsBar()
            .background(Color.ground)
            #if DEBUG
            .defaultScrollAnchor(JournalDebug.startsAtEnd ? .bottom : .top)
            #endif
            .overlay {
                if let month, month.isEmpty {
                    VStack(spacing: Space.medium) {
                        Group {
                            if month.isJournalEmpty { CatNote("No visits yet", .cameraFirst, width: 220) } else { CatNote("No visits this month", .napping) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("journal-empty")
                        if month.isJournalEmpty {
                            Button("Take a photo") { model.startCapture() }
                                .buttonStyle(.quietCapsule)
                                .accessibilityIdentifier("journal-capture")
                        }
                    }
                }
            }
            // As in Money: a swipe to the right is back in time.
            .gesture(SidewaysPan(ended: step))
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            // The month is the heading.
            .toolbar(removing: .title)
            .toolbar { tools }
            .marksSample(model.isDemo)
            .navigationDestination(for: JournalRoute.self) { route in
                switch route {
                case .visit(let id): VisitPage(visitID: id)
                case .lost: LostPhotosView()
                case .search(let words): JournalSearchView(words) { path.append(.visit($0)) }
                case .cities: CitiesView()
                case .trip(let id): TripView(id: id)
                }
            }
            .task(id: LoadKey(journal: model.journalRevision, ledger: model.revision, period: period)) { await load() }
        }
        .onChange(of: model.visitToShow, initial: true) { _, asked in
            guard let asked else { return }
            model.visitToShow = nil
            path = [.visit(asked)]
        }
        .onChange(of: model.searchToShow, initial: true) { _, asked in
            guard let asked else { return }
            model.searchToShow = nil
            path = [.search(asked)]
        }
        .onChange(of: model.tripToShow, initial: true) { _, asked in
            guard let asked else { return }
            model.tripToShow = nil
            path = [.trip(asked)]
        }
        .photoViewer($viewing, in: photos)
        .recap($recap)
        .shareVisitSheet($sharing)
        .sheet(item: $week) { WeekSheetView($0) }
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
            // Side by side while they fit, so the first photo stays high on the page.
            WrappingRow { lines }
        }
    }

    /// The month's counts, and what there is besides the month.
    @ViewBuilder
    private var lines: some View {
        if let month {
            if !month.rows.isEmpty {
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
            ForEach(month.trips) { trip in
                line(trip.words) { path.append(.trip(trip.id)) }
                    .accessibilityHint("Opens the trip")
                    .accessibilityIdentifier("journal-trip")
            }
            if month.period.contains(model.now) {
                if let sheet = month.week {
                    line("Your week, \(sheet.items.count) photos") { week = WeekRequest(sheet: sheet) }
                        .accessibilityHint("Opens the week’s photos on one sheet")
                        .accessibilityIdentifier("journal-week")
                }
                if let year = month.offeredYear {
                    line("Your \(year.start.formatted(.dateTime.year()))") { openYear(year.start) }
                        .accessibilityHint("Opens the year’s recap")
                        .accessibilityIdentifier("journal-year")
                }
                if !month.lost.isEmpty {
                    line(month.lost.count == 1 ? "1 photo without a place" : "\(month.lost.count) photos without a place") { path.append(.lost) }
                        .accessibilityIdentifier("journal-lost")
                }
            }
        }
    }

    /// Something about more than this month, as quiet as its counts.
    private func line(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.half) {
                Text(words).monospacedDigit().multilineTextAlignment(.leading)
                Image(systemName: "chevron.right").font(TextRole.stamp.font).accessibilityHidden(true)
            }
            .type(.sub)
            .frame(minHeight: Row.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .fades()
    }

    /// Nothing to step through in a journal nobody has written in yet.
    private var canStep: Bool { !isCurrent || month?.hasEarlier == true }

    private var steps: some View {
        HStack(spacing: 0) {
            Button("Earlier", systemImage: "chevron.left") { show(period.previous(model.calendar)) }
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
        if let month, !month.isJournalEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { path.append(.search("")) }
                    .accessibilityIdentifier("journal-search")
            }
        }
        // One button for the rest: how the month is laid out, and looking back.
        if let month, !month.isJournalEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    // Without a photo there is no grid to switch to.
                    if !month.photoRows.isEmpty {
                        Button(layout == .feed ? "Show as a grid" : "Show as a feed", systemImage: layout == .feed ? "square.grid.3x3" : "rectangle.grid.1x2") {
                            layout = layout == .feed ? .grid : .feed
                            JournalLayout.remembered = layout
                        }
                        .accessibilityIdentifier("journal-layout")
                    }
                    Button("Cities and trips", systemImage: "suitcase") { path.append(.cities) }
                        .accessibilityIdentifier("journal-cities")
                    if month.hasYear {
                        Section {
                            if !month.rows.isEmpty { Button("\(month.period.title) recap") { openRecap() } }
                            let start = month.period.interval.start
                            Button("\(start.formatted(.dateTime.year())) recap") { openYear(start) }
                                .accessibilityIdentifier("journal-year-recap")
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .menuOrder(.fixed)
                .accessibilityIdentifier("journal-more")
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
                .fades()
            }
            unplaced(month)
        case .grid:
            grid(month)
            let rest = month.rows.filter { $0.visit.moment == nil }
            ForEach(Array(rest.enumerated()), id: \.element.id) { index, row in
                VisitCell(row: row, payment: month.payments[row.id], namespace: photos) {}
                    .padding(.top, index == 0 ? Space.large : gap(above: index, in: rest))
                    .fades()
            }
            unplaced(month)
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

    /// Three upright photos to a row. What has no photo follows as rows.
    private func grid(_ month: JournalMonth) -> some View {
        PhotoGrid(photos: month.viewed, viewing: $viewing, namespace: photos) { photo in
            Button("Open the visit", systemImage: "text.below.photo") { path.append(.visit(photo.id)) }
            if month.rows.contains(where: { $0.id == photo.id && $0.place != nil }) {
                Button("Share a picture", systemImage: "square.and.arrow.up") { sharing = VisitRef(id: photo.id) }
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
                    .fades()
            }
        }
    }

    // MARK: - Doing

    private func show(_ next: SpendingPeriod) {
        anchor = next.contains(model.now) ? nil : next.interval.start
    }

    /// A swipe goes where the arrows do, and nowhere they can't.
    private func step(_ distance: CGFloat) {
        guard abs(distance) > 60 else { return }
        if distance > 0 {
            if month?.hasEarlier == true { show(period.previous(model.calendar)) }
        } else if !isCurrent {
            show(period.next(model.calendar))
        }
    }

    private func openYear(_ date: Date) { recap = RecapRequest(span: .year, date: date) }

    private func openRecap() {
        guard let month, !month.rows.isEmpty else { return }
        let start = month.period.interval.start
        recap = RecapRequest(date: start, ready: ahead.flatMap { $0.recap.interval.contains(start) ? .month($0) : nil })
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
            let loaded = try await JournalMonth.load(
                period, journal: journal, ledger: ledger, travels: try await model.travels(), now: model.now, calendar: model.calendar
            )
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            // In the month on screen a deleted visit goes and a placed payment
            // moves up. Another month comes in as a whole.
            let isSame = month?.period == loaded.period
            withAnimation(isSame ? Motion.gentle(Motion.move) : nil) { month = loaded }
            #if DEBUG
            applyDebug(loaded)
            #endif
            guard !loaded.rows.isEmpty else { return }
            let recap = try? await RecapMonth.load(containing: loaded.period.interval.start, journal: journal, ledger: ledger, catalogue: model.catalogue, calendar: model.calendar)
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
        case "year": openYear(month.period.interval.start)
        case "photo": if let first = month.viewed.first { viewing = PhotoViewing(photos: month.viewed, first: first.id) }
        case "unplaced": placing = month.unplaced.first
        case "search": path = [.search(JournalDebug.search ?? "")]
        case "week", "weekpicture": Task { week = await WeekRequest.debug(journal: model.journal, now: model.now) }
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
