import DaijinCore
import SwiftUI

/// Pages the Journal can push.
enum JournalRoute: Hashable {
    case visit(Visit.ID)
    /// Photos that were kept without a place.
    case lost
    /// With these words typed already, or none.
    case search(String)
    case trip(Trip.ID)
    /// What was deleted in the last thirty days.
    case deleted
}

/// A month of visits, newest first, as a feed of photos or a grid of them. It
/// opens on the newest month with something in it. The heading steps through the
/// others, and under it lies what there is to look back on.
struct JournalView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    /// A moment in the month shown. `nil` is the newest month, so the Journal
    /// follows the user into the next one.
    @State private var anchor: Date?
    /// The last step went to an earlier month: which side the page turns from.
    @State private var isGoingBack = true
    @State private var hasFailed = false
    @State private var hasDeleted = false
    @State private var isProfileOpen = false
    @State private var month: JournalMonth?
    /// What the visits say of the month, for the cat at its end.
    @State private var mood: MonthMood?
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
        var anchor: Date?
        var isMoneyOn: Bool
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    if let month {
                        covers(month)
                        LazyVStack(alignment: .leading, spacing: 0) { content(month) }
                            .contentShape(.rect)
                            // As in Money: a swipe to the right is back in time.
                            .gesture(SidewaysPan(ended: step))
                            .turnsPage(on: Shown(period: month.period, layout: layout), isBack: isGoingBack)
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.small)
                .padding(.bottom, Space.extraLarge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .followsPhotoViewer(viewing)
            .clearsBar()
            .pageGround()
            #if DEBUG
            .defaultScrollAnchor(JournalDebug.startsAtEnd ? .bottom : .top)
            #endif
            .overlay { if let month, month.isEmpty { nothing(month) } }
            .showsFailure($hasFailed, isBlank: month == nil) { await load() }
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
                case .trip(let id): TripView(id: id)
                case .deleted: RecentlyDeletedView()
                }
            }
            .task(id: LoadKey(journal: model.journalRevision, ledger: model.revision, anchor: anchor, isMoneyOn: model.isMoneyOn)) { await load() }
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
        .sheet(isPresented: $isProfileOpen) { ProfileView(city: model.chosenCity ?? .chennai, town: model.chosenTown) }
        .visitUndoBar(isInFront: model.tab == .journal)
        // A payment put aside is a change of the ledger, with the ledger's Undo.
        .ledgerBottomBar()
        .sensoryFeedback(Haptic.selection, trigger: month?.period) { old, _ in old != nil }
        .sensoryFeedback(Haptic.selection, trigger: layout)
    }

    // MARK: - Heading

    /// What is on screen. It changes with the rows, never ahead of them.
    private var shown: SpendingPeriod { month?.period ?? SpendingPeriod(.month, containing: anchor ?? model.clock, calendar: model.calendar) }

    private var heading: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.small))
        return VStack(alignment: .leading, spacing: 0) {
            row {
                name.frame(maxWidth: .infinity, alignment: .leading)
                if canStep { steps }
            }
            // Side by side while they fit, so the first photo stays high on the page.
            WrappingRow { lines }
        }
    }

    /// The month's name, which offers every month with something in it.
    @ViewBuilder
    private var name: some View {
        if let months = month?.months, months.count > 1 {
            Menu {
                Picker("Month", selection: Binding { shown.interval.start } set: { show($0) }) {
                    ForEach(months, id: \.start) { Text(title($0)).tag($0.start) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                    Text(shown.title).type(.display).shrinksToFit(.display)
                    Image(systemName: "chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
                }
                .frame(minHeight: Row.target, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shown.title)
            .accessibilityHint("Offers other months")
            .accessibilityAddTraits([.isHeader, .isButton])
            .accessibilityIdentifier("journal-month")
        } else {
            Text(shown.title)
                .type(.display)
                .shrinksToFit(.display)
                .frame(minHeight: Row.target, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("journal-month")
        }
    }

    private func title(_ month: DateInterval) -> String {
        SpendingPeriod(.month, containing: month.start, calendar: model.calendar).title
    }

    /// The month's counts, and photos that still look for their place.
    @ViewBuilder
    private var lines: some View {
        if let month {
            if !month.rows.isEmpty {
                Button { openRecap() } label: {
                    HStack(spacing: Space.half) {
                        Facts(month.counts(showsAmounts: model.showsAmountsOutsideMoney))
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
            if month.later == nil, !month.lost.isEmpty {
                Button { path.append(.lost) } label: {
                    HStack(spacing: Space.half) {
                        Text(month.lost.count == 1 ? "1 photo without a place" : "\(month.lost.count) photos without a place")
                            .monospacedDigit()
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").font(TextRole.stamp.font).accessibilityHidden(true)
                    }
                    .type(.sub)
                    .frame(minHeight: Row.target, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("journal-lost")
                .fades()
            }
        }
    }

    /// Something to look back on, as a print under the heading.
    private struct Cover: Identifiable {
        var id: String
        var title: String
        var detail: String
        var moment: Moment?
        var stamp: StampArt?
        var hint: String
        var open: () -> Void
    }

    private func covers(of month: JournalMonth) -> [Cover] {
        var all: [Cover] = []
        // The week and the year belong to now, not to an earlier month.
        if month.later == nil, let sheet = month.week {
            all.append(Cover(
                id: "journal-week", title: WeekSheet.offered(on: model.clock, calendar: model.calendar) == nil ? "Last week" : "Your week", detail: TravelWords.photos(sheet.items.count), moment: sheet.items.last?.moment,
                hint: "Opens the week’s photos on one sheet"
            ) { week = WeekRequest(sheet: sheet) })
        }
        for trip in month.trips {
            all.append(Cover(
                id: "journal-trip", title: trip.name, detail: trip.detail, moment: trip.moment, stamp: trip.town.map { StampArt($0) }, hint: "Opens the trip"
            ) { path.append(.trip(trip.id)) })
        }
        if month.photoRows.count > 2 {
            all.append(Cover(
                id: "journal-recap-print", title: month.period.title, detail: "Recap", moment: month.photoRows.last?.visit.moment, hint: "Opens the month’s recap"
            ) { openRecap() })
        }
        if month.later == nil, let year = month.offeredYear {
            all.append(Cover(
                id: "journal-year", title: "Your \(year.start.formatted(.dateTime.year()))", detail: "Recap", moment: year.moment, hint: "Opens the year’s recap"
            ) { openYear(year.start) })
        }
        return all
    }

    @ViewBuilder
    private func covers(_ month: JournalMonth) -> some View {
        let all = covers(of: month)
        if !all.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Space.medium) {
                    ForEach(Array(all.enumerated()), id: \.offset) { index, cover in
                        Button(action: cover.open) {
                            PaperPrint(title: cover.title, detail: cover.detail, moment: cover.moment, stamp: cover.stamp, index: index)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(cover.title), \(cover.detail)")
                        .accessibilityHint(cover.hint)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier(cover.id)
                    }
                }
                .padding(.vertical, Space.small)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .contentMargins(.horizontal, Space.page, for: .scrollContent)
            // Runs from edge to edge of a page that has margins.
            .padding(.horizontal, -Space.page)
            .padding(.bottom, Space.medium)
        }
    }

    /// Nothing to step through with one month.
    private var canStep: Bool { month?.earlier != nil || month?.later != nil }

    private var steps: some View {
        HStack(spacing: 0) {
            Button("Earlier", systemImage: "chevron.left") { if let earlier = month?.earlier { show(earlier.start) } }
                .disabled(month?.earlier == nil)
                .accessibilityIdentifier("journal-earlier")
            Button("Later", systemImage: "chevron.right") { if let later = month?.later { show(later.start) } }
                .disabled(month?.later == nil)
                .accessibilityIdentifier("journal-later")
        }
        .buttonStyle(StepStyle())
        // The pair ends at the page's edge, where the photos do.
        .padding(.trailing, -Space.row)
    }

    @ToolbarContentBuilder
    private var tools: some ToolbarContent {
        if let month, month.later != nil, let newest = month.months.first {
            ToolbarItem(placement: .topBarTrailing) {
                Button(newest.contains(model.clock) ? "This month" : title(newest)) { show(newest.start) }
                    .accessibilityIdentifier("journal-now")
            }
        }
        if let month, !month.isJournalEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { path.append(.search("")) }
                    .accessibilityIdentifier("journal-search")
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            Button("Profile", systemImage: "person.crop.circle") { isProfileOpen = true }
                .accessibilityIdentifier("journal-profile")
        }
        // One button for the rest: how the month is laid out, and looking back.
        if let month, !month.isJournalEmpty || hasDeleted {
            ToolbarItem(placement: .topBarTrailing) { more(month) }
        }
    }

    private func more(_ month: JournalMonth) -> some View {
        Menu {
            // Without a photo there is no grid to switch to.
            if !month.photoRows.isEmpty {
                Button(layout == .feed ? "Show as a grid" : "Show as a feed", systemImage: layout == .feed ? "square.grid.3x3" : "rectangle.grid.1x2") {
                    layout = layout == .feed ? .grid : .feed
                    JournalLayout.remembered = layout
                }
                .accessibilityIdentifier("journal-layout")
            }
            if month.hasYear {
                Section {
                    if let sheet = month.week { Button("Last week", systemImage: "calendar") { week = WeekRequest(sheet: sheet) } }
                    if !month.rows.isEmpty { Button("\(month.period.title) recap", systemImage: "sparkles") { openRecap() } }
                    let start = month.period.interval.start
                    Button("\(start.formatted(.dateTime.year())) recap", systemImage: "sparkles.rectangle.stack") { openYear(start) }
                        .accessibilityIdentifier("journal-year-recap")
                }
            }
            if hasDeleted {
                Button("Recently deleted", systemImage: "trash") { path.append(.deleted) }
                    .accessibilityIdentifier("journal-deleted")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityIdentifier("journal-more")
    }

    // MARK: - Nothing here

    private func nothing(_ month: JournalMonth) -> some View {
        VStack(spacing: Space.medium) {
            Group {
                if month.isJournalEmpty { CatNote("No visits yet", .cameraFirst, width: 220) } else { CatNote("No visits this month", .napping) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("journal-empty")
            if month.isJournalEmpty {
                Button("Take a photo") { model.startCapture() }
                    .buttonStyle(.quietCapsule(.persimmon))
                    .accessibilityIdentifier("journal-capture")
            } else if let newest = month.months.first {
                Button("Go to \(title(newest))") { show(newest.start) }
                    .buttonStyle(.quietCapsule(.persimmon))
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
                    viewing = PhotoViewing(photos: viewed(month), first: row.id)
                }
                .padding(.top, gap(above: index, in: month.rows))
                .fades()
            }
        case .grid:
            grid(month)
            let rest = month.rows.filter { $0.visit.moment == nil }
            ForEach(Array(rest.enumerated()), id: \.element.id) { index, row in
                VisitCell(row: row, payment: month.payments[row.id], namespace: photos) {}
                    .padding(.top, index == 0 ? Space.large : gap(above: index, in: rest))
                    .fades()
            }
        }
        if !month.unplaced.isEmpty {
            UnplacedPayments(items: month.unplaced) { placing = $0 }.padding(.top, month.rows.isEmpty ? 0 : Space.small)
        }
        // The cat has the last word.
        if let mood, !typeSize.isAccessibilitySize { MonthMoodView(mood: mood).padding(.top, Space.extraLarge * 2) }
    }

    /// The month's photos as the viewer pages through them, newest first.
    private func viewed(_ month: JournalMonth) -> [ViewedPhoto] {
        month.rows.viewed(model.showsAmountsOutsideMoney ? month.payments : [:])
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
        PhotoGrid(photos: viewed(month), viewing: $viewing, namespace: photos) { photo in
            Button("Open the visit", systemImage: "text.below.photo") { path.append(.visit(photo.id)) }
            if month.rows.contains(where: { $0.id == photo.id && $0.place != nil }) {
                Button("Share a picture", systemImage: "square.and.arrow.up") { sharing = VisitRef(id: photo.id) }
            }
        }
        .padding(.top, Space.small)
    }

    // MARK: - Doing

    /// The month with this day in it. The newest is followed, not held on to.
    private func show(_ date: Date) {
        isGoingBack = date < shown.interval.start
        anchor = month?.months.first?.start == date ? nil : date
    }

    /// A swipe goes where the arrows do, and nowhere they can't.
    private func step(_ distance: CGFloat) {
        guard abs(distance) > 60, let next = distance > 0 ? month?.earlier : month?.later else { return }
        show(next.start)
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
           let earlier = model.calendar.date(byAdding: .month, value: -JournalDebug.monthsBack, to: model.clock) {
            anchor = SpendingPeriod(.month, containing: earlier, calendar: model.calendar).interval.start
            return
        }
        #endif
        do {
            let now = model.clock, calendar = model.calendar
            let records = try await journal.records()
            // Without Money nothing asks where a payment was.
            let unlinked = try await model.isMoneyOn ? ledger.unlinkedEatingOutPayments() : []
            let months = records.months(alongside: unlinked.map(\.occurredAt), calendar: calendar)
            let reading = JournalMonth.Reading(
                records: records, travels: try await model.travels(records: records), unlinked: unlinked, months: months
            )
            let period = SpendingPeriod(.month, containing: anchor ?? months.first?.start ?? now, calendar: calendar)
            let loaded = try await JournalMonth.load(period, from: reading, journal: journal, ledger: ledger, now: now, calendar: calendar)
            let deleted = try await !journal.recentlyDeletedVisits(now: now).isEmpty
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            hasDeleted = deleted
            // In the month on screen a deleted visit goes and a placed payment
            // moves up. Another month comes in as a whole.
            let isSame = month?.period == loaded.period
            withAnimation(isSame ? Motion.gentle(Motion.move) : nil) {
                month = loaded
                mood = MonthMood(loaded.rows, isAway: !loaded.trips.isEmpty)
            }
            #if DEBUG
            applyDebug(loaded)
            #endif
            guard !loaded.rows.isEmpty else { return }
            // Stepping on through the months, nobody asks for these recaps.
            try await Task.sleep(for: .milliseconds(500))
            let recap = try? await RecapMonth.load(
                containing: loaded.period.interval.start, journal: journal, ledger: ledger, catalogue: model.catalogue, calendar: calendar, records: records
            )
            // Another ledger's month is never kept for this one.
            guard !Task.isCancelled, journal.kind == model.ledger else { return }
            ahead = recap
        } catch is CancellationError {
            return
        } catch {
            hasFailed = model.couldNotLoad("The journal", isBlank: month == nil)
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
        case "photo": if let first = viewed(month).first { viewing = PhotoViewing(photos: viewed(month), first: first.id) }
        case "unplaced": placing = month.unplaced.first
        case "deleted": path = [.deleted]
        case "search": path = [.search(JournalDebug.search ?? "")]
        case "week", "weekpicture": Task { week = await WeekRequest.debug(journal: model.journal, now: model.clock) }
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
