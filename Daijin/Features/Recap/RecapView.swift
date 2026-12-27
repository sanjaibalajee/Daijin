import DaijinCore
import SwiftUI

/// What to look back on: a month, or a whole year.
struct RecapRequest: Identifiable {
    enum Span: Hashable {
        case month, year
    }

    var span = Span.month
    /// Any moment in it.
    var date: Date
    /// As the Journal read it ahead, so the recap opens with something on it.
    /// It is read again either way.
    var ready: RecapStory?

    var id: String { "\(span) \(date.timeIntervalSinceReferenceDate)" }
}

/// Where something in a recap leads.
enum RecapLink {
    /// The map, with the place's sheet open.
    case place(Place.ID)
    /// Its neighbourhood, over the recap.
    case area(AreaRef)
    /// The trip, in the Journal.
    case trip(Trip.ID)
}

extension View {
    /// Opens a recap over everything. Set the request to open it; it clears
    /// itself on closing.
    func recap(_ request: Binding<RecapRequest?>) -> some View { modifier(RecapCover(request: request)) }
}

private struct RecapCover: ViewModifier {
    @Binding var request: RecapRequest?
    @Environment(AppModel.self) private var app
    /// A place picked in the recap. The map shows it once the recap is gone.
    @State private var wanted: Place.ID?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $request) {
            RecapPoster.discard()
            if let place = wanted { app.showPlace(place) }
            wanted = nil
        } content: { request in
            RecapView(request: request) { wanted = $0 }
        }
    }
}

/// A month or a year looked back on, one page at a time and at the reader's own
/// pace. The month: how much, what was new, where most, which neighbourhoods,
/// the stamps, and what it cost for whoever asked for amounts beside visits. The
/// year has pages of its own (`RecapYear`). The last page is a picture to share,
/// which has no amount, and which can be handed on from any page.
///
/// Dark in both modes, like the photo viewer: every page stands in the colors of its photo.
///
/// At the accessibility text sizes a page may be taller than the screen. It then
/// scrolls like any other, so nothing is cut or left out.
struct RecapView: View {
    private let request: RecapRequest
    /// Told which place the map should show, just before the recap closes.
    private let leave: (Place.ID) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: RecapStory?
    @State private var current: RecapPage?
    /// Pages that have been in front once. What moves on a page moves then, and not again.
    @State private var seen: Set<RecapPage> = []
    @State private var picture: RecapPicture?
    /// Private photos the user put on the picture.
    @State private var chosen: Set<Visit.ID> = []
    /// Nothing could be read, which the page goes on saying after the alert.
    @State private var hasFailed = false
    /// The neighbourhood open over the recap.
    @State private var area: AreaRef?

    init(request: RecapRequest, leave: @escaping (Place.ID) -> Void) {
        self.request = request
        self.leave = leave
        _loaded = State(initialValue: request.ready)
    }

    private var pages: [RecapPage] { loaded?.pages(showsCost: app.showsAmountsOutsideMoney) ?? [] }
    private var front: RecapPage { current ?? pages.first ?? .opening }

    var body: some View {
        GeometryReader { screen in
            let insets = screen.safeAreaInsets
            let height = screen.size.height + insets.top + insets.bottom
            let isLarge = typeSize.isAccessibilitySize
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(pages) { page in
                        content(page, width: min(screen.size.width, 640) - Space.page * 2, height: height)
                            .padding(.horizontal, Space.page)
                            .frame(maxWidth: 640)
                            // Below the close button, above the home indicator.
                            .padding(.top, insets.top + Row.target + Space.large)
                            .padding(.bottom, insets.bottom + Space.large)
                            .frame(width: screen.size.width, height: isLarge ? nil : height)
                            .frame(minHeight: height)
                            .scrollTransition(.interactive, axis: .vertical) { [reduceMotion] content, phase in
                                content
                                    .opacity(isLarge ? 1 : 1 - min(1, abs(phase.value) * 1.6))
                                    .offset(y: reduceMotion || isLarge ? 0 : phase.value * 12)
                            }
                            // A page taller than the screen never shows as a whole.
                            .onScrollVisibilityChange(threshold: isLarge ? 0.1 : 0.6) { isInFront in
                                if isInFront { seen.insert(page) }
                            }
                            .contentShape(.rect)
                            // As in a story: a tap beside everything that opens goes on.
                            .onTapGesture { if !isLarge { goOn(from: page) } }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("recap-page-\(page)")
                            .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(PageByPage(isOn: !isLarge))
            .scrollPosition(id: $current, anchor: isLarge ? .top : nil)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
        }
        .background {
            // One page's colors go over into the next one's.
            ZStack { RecapBackdrop(photo: loaded?.photo(behind: front), tint: front.tint).id(front).fades() }
                .motion(Motion.move, value: front)
                .background(Color.black.ignoresSafeArea())
        }
        .showsFailure($hasFailed, isBlank: loaded == nil) { await load() }
        .overlay(alignment: .top) { controls }
        // White words on the photo's colors, whatever the iPhone is set to.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task { await load() }
        .task(id: loaded?.poster(puttingBack: chosen)) { await draw() }
        .sensoryFeedback(Haptic.stamp, trigger: seen.contains(.stamps)) { _, landed in landed }
        .accessibilityAction(.escape) { dismiss() }
        .sheet(item: $area) { area in
            NavigationStack { NeighbourhoodPage(area: area, isSheet: true) { open(.place($0)) } }
        }
        .presentsProblems()
    }

    private func open(_ link: RecapLink) {
        switch link {
        case .place(let id):
            leave(id)
            dismiss()
        case .area(let ref): area = ref
        case .trip(let id):
            app.tripToShow = id
            dismiss()
        }
    }

    /// Close and Share, and between them how far this is: a bar for each page, filled up to the one in front.
    private var controls: some View {
        HStack(spacing: Space.row) {
            Button { dismiss() } label: { circle("xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("recap-close")
            HStack(spacing: Space.half) {
                if pages.count > 1 {
                    ForEach(pages) { page in
                        Capsule().fill(Color.primary.opacity(page.rawValue <= front.rawValue ? 0.95 : 0.3)).frame(height: 3)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .motion(Motion.quick, value: front)
            .accessibilityHidden(true)
            Group {
                // The last page has a larger one of its own.
                if let picture, front != .share {
                    ShareLink(item: picture.file, preview: SharePreview(loaded?.poster(puttingBack: chosen).title ?? "", image: Image(uiImage: picture.image))) {
                        circle("square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share a picture")
                    .accessibilityIdentifier("recap-share-now")
                    .fades()
                }
            }
            .frame(width: Row.target, height: Row.target)
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.small)
        .frame(maxWidth: 640)
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .type(.body)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: Row.target, height: Row.target)
            .contentShape(.circle)
            .floatingSurface(in: .circle, isInteractive: true)
    }

    private func goOn(from page: RecapPage) {
        guard let index = pages.firstIndex(of: page), index + 1 < pages.count else { return }
        withAnimation(Motion.gentle(Motion.move)) { current = pages[index + 1] }
    }

    // MARK: - Pages

    @ViewBuilder
    private func content(_ page: RecapPage, width: CGFloat, height: CGFloat) -> some View {
        let isSeen = seen.contains(page)
        switch loaded {
        case .month(let month): content(page, of: month, width: width, isSeen: isSeen)
        case .year(let year): content(page, of: year, width: width, height: height, isSeen: isSeen)
        case nil: EmptyView()
        }
    }

    @ViewBuilder
    private func content(_ page: RecapPage, of month: RecapMonth, width: CGFloat, isSeen: Bool) -> some View {
        switch page {
        case .opening:
            OpeningPage(
                title: month.title, photos: month.photos, visitCount: month.recap.visitCount, placeCount: month.recap.placeCount,
                width: width, isSeen: isSeen, mood: month.mood
            )
        case .newPlaces: NewPlacesPage(places: month.newPlaces, width: width, isSeen: isSeen, open: open)
        case .top: TopPlacesPage(month: month, open: open)
        case .areas: AreasPage(month: month, isSeen: isSeen, open: open)
        case .stamps: StampsPage(month: month, isSeen: isSeen, open: open)
        // Only what stands behind a visit. A payment without a place isn't in it.
        case .cost: CostPage(title: "Your visits cost", spent: month.spent)
        case .share: share(month.poster(puttingBack: chosen))
        case .first, .returned, .home, .busiest, .dish, .wall, .travels, .together: EmptyView()
        }
    }

    @ViewBuilder
    private func content(_ page: RecapPage, of year: RecapYear, width: CGFloat, height: CGFloat, isSeen: Bool) -> some View {
        let recap = year.recap
        switch page {
        case .opening:
            OpeningPage(
                title: year.title, photos: recap.photos, visitCount: recap.visitCount, placeCount: recap.placeCount, width: width, isSeen: isSeen
            )
        case .first: if let first = recap.first { FirstVisitPage(row: first, width: width, open: open) }
        case .newPlaces:
            NewPlacesPage(places: recap.newPlaces.map { .init(place: $0.place, moment: $0.moment) }, width: width, isSeen: isSeen, open: open)
        case .returned: if let returned = recap.returned { ReturnedPage(returned: returned, width: width, open: open) }
        case .home: if let home = recap.home { HomePage(home: home, width: width, open: open) }
        case .busiest:
            // Tall on a tall iPhone, or the chart is a strip in an empty page.
            if let busiest = recap.busiest { BusiestPage(months: year.months, busiest: busiest, height: min(max(height * 0.42, 180), 420)) }
        case .dish: if let dish = recap.dish { DishPage(dish: dish) }
        case .wall: WallPage(photos: recap.wall, count: recap.photos.count, width: width, isSeen: isSeen)
        case .travels: TravelsPage(year: year, width: width, open: open)
        case .together: if let companion = recap.companion { TogetherPage(companion: companion) }
        // The same figure as its line in Money, visits or not.
        case .cost: CostPage(title: "Eating out cost", spent: year.spent)
        case .share: share(year.poster(puttingBack: chosen))
        case .top, .areas, .stamps: EmptyView()
        }
    }

    private func share(_ content: RecapPoster.Content) -> some View {
        SharePage(content: content, picture: picture, held: loaded?.held ?? [], chosen: $chosen)
    }

    private func read(journal: JournalStore, ledger: LedgerStore) async throws -> RecapStory {
        let records = try await journal.records()
        switch request.span {
        case .month:
            return .month(try await RecapMonth.load(
                containing: request.date, journal: journal, ledger: ledger, catalogue: app.catalogue, calendar: app.calendar, records: records
            ))
        case .year:
            var companions = app.companionsInYear
            #if DEBUG
            if let name = JournalDebug.companion { companions = { _ in [.init(name: name, visitCount: 6)] } }
            #endif
            return .year(try await RecapYear.load(
                containing: request.date, journal: journal, ledger: ledger, catalogue: app.catalogue, travels: try await app.travels(records: records),
                companions: companions, calendar: app.calendar, records: records
            ))
        }
    }

    private func load() async {
        guard let journal = app.journal, let ledger = app.store else { return }
        do {
            let story = try await read(journal: journal, ledger: ledger)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            loaded = story
            #if DEBUG
            let asked = JournalDebug.recapPage
            if asked > 0, pages.indices.contains(asked) { current = pages[asked] }
            #endif
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("The recap", isBlank: loaded == nil)
        }
    }

    /// The picture as it is now, with what was left out of it left out.
    private func draw() async {
        guard let content = loaded?.poster(puttingBack: chosen) else { return }
        // The old one may show what was just taken off, so it goes first.
        picture = nil
        let made = await RecapPoster.render(content, moments: app.moments)
        guard !Task.isCancelled else { return }
        guard let made else {
            app.problem = "The picture couldn’t be made. Your iPhone may be full."
            return
        }
        // Comes in softly over the empty sheet that held its place.
        withAnimation(Motion.fade) { picture = RecapPicture(image: made.image, file: made.file) }
    }
}

/// One page to a swipe, or free scrolling.
private struct PageByPage: ScrollTargetBehavior {
    var isOn: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if isOn { PagingScrollTargetBehavior().updateTarget(&target, context: context) }
    }
}
