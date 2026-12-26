import DaijinCore
import SwiftUI

/// Which month to look back on.
struct RecapRequest: Identifiable {
    /// Any moment in it.
    var month: Date
    /// The month as the Journal read it ahead, so the recap opens with
    /// something on it. It is read again either way.
    var ready: RecapMonth?

    var id: Date { month }
}

extension View {
    /// Opens a month's recap over everything. Set the request to open it; it
    /// clears itself on closing.
    func recap(_ request: Binding<RecapRequest?>) -> some View {
        fullScreenCover(item: request, onDismiss: RecapPoster.discard) { RecapView(request: $0) }
    }
}

/// A month looked back on, one page at a time and at the reader's own pace:
/// how much, what was new, where most, which neighbourhoods, the stamps, and
/// what it cost. The last page is a picture to share, which has no amount.
///
/// At the accessibility text sizes a page may be taller than the screen. It then
/// scrolls like any other, so nothing is cut or left out.
struct RecapView: View {
    private let month: Date
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: RecapMonth?
    @State private var current: RecapPage?
    /// Pages that have been in front once. What moves on a page moves then, and not again.
    @State private var seen: Set<RecapPage> = []
    @State private var poster: UIImage?
    @State private var posterFile: URL?

    init(request: RecapRequest) {
        month = request.month
        _loaded = State(initialValue: request.ready)
    }

    var body: some View {
        GeometryReader { screen in
            let insets = screen.safeAreaInsets
            let height = screen.size.height + insets.top + insets.bottom
            let isLarge = typeSize.isAccessibilitySize
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(loaded?.pages ?? []) { page in
                        content(page, width: min(screen.size.width, 640) - Space.page * 2)
                            .padding(.horizontal, Space.page)
                            .frame(maxWidth: 640)
                            // Below the close button, above the home indicator.
                            .padding(.top, insets.top + Row.target + Space.medium)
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
        .background(Color.ground.ignoresSafeArea())
        .overlay(alignment: .topLeading) { close }
        .overlay(alignment: .trailing) { marks }
        .task { await load() }
        .sensoryFeedback(Haptic.stamp, trigger: seen.contains(.stamps)) { _, landed in landed }
        .accessibilityAction(.escape) { dismiss() }
    }

    private var close: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .type(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: Row.target, height: Row.target)
                .contentShape(.circle)
                .floatingSurface(in: .circle, isInteractive: true)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Space.page)
        .padding(.top, Space.small)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("recap-close")
    }

    /// Where in the month's pages this is: one mark each, the one in front in ink.
    @ViewBuilder
    private var marks: some View {
        if let pages = loaded?.pages, pages.count > 1 {
            VStack(spacing: Space.small) {
                ForEach(pages) { page in
                    Circle()
                        .fill(page == (current ?? pages.first) ? Color.primary : Color.secondaryInk.opacity(0.35))
                        .frame(width: 6, height: 6)
                }
            }
            // In the middle of the margin, beside the page and never on it.
            .padding(.trailing, (Space.page - 6) / 2)
            .motion(Motion.quick, value: current)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Pages

    @ViewBuilder
    private func content(_ page: RecapPage, width: CGFloat) -> some View {
        if let loaded {
            let isSeen = seen.contains(page)
            switch page {
            case .opening: OpeningPage(month: loaded, width: width, isSeen: isSeen)
            case .newPlaces: NewPlacesPage(month: loaded, width: width, isSeen: isSeen)
            case .top: TopPlacesPage(month: loaded)
            case .areas: AreasPage(month: loaded, isSeen: isSeen)
            case .stamps: StampsPage(month: loaded, isSeen: isSeen)
            case .cost: CostPage(month: loaded)
            case .share: SharePage(content: loaded.poster, poster: poster, file: posterFile)
            }
        }
    }

    private func load() async {
        guard let journal = app.journal, let ledger = app.store else { return }
        do {
            let month = try await RecapMonth.load(containing: month, journal: journal, ledger: ledger, calendar: app.calendar)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            loaded = month
            #if DEBUG
            let asked = JournalDebug.recapPage
            if asked > 0, month.pages.indices.contains(asked) { current = month.pages[asked] }
            #endif
            if let made = await RecapPoster.render(month.poster, moments: app.moments), !Task.isCancelled {
                poster = made.image
                posterFile = made.file
            }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "The recap couldn’t be loaded. Unlock your iPhone and try again."
            dismiss()
        }
    }
}

/// One page to a swipe, or free scrolling.
private struct PageByPage: ScrollTargetBehavior {
    var isOn: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if isOn { PagingScrollTargetBehavior().updateTarget(&target, context: context) }
    }
}

// MARK: - Pieces

/// A page's content, leading and in the middle of its height.
private struct RecapLayout<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// "9 visits": the number in ink, the word in gray. The number rolls in once,
/// when its page first comes in front, and stands still under Reduce Motion.
private struct Figure: View {
    var number: Int
    var noun: String
    var isSeen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = isSeen || reduceMotion ? number : 0
        Text("\(Text(shown, format: .number).foregroundStyle(Color.primary)) \(number == 1 ? noun : noun + "s")")
            .type(.display)
            .foregroundStyle(Color.secondaryInk)
            .monospacedDigit()
            .rollsDigits(shown, towards: Double(shown))
            .shrinksToFit(.display, lines: 2)
            .accessibilityLabel(RecapMonth.count(number, noun))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A page's headline that isn't a count.
private struct Headline: View {
    var text: String

    var body: some View {
        Text(text).type(.display).shrinksToFit(.display, lines: 2).accessibilityAddTraits(.isHeader)
    }
}

/// Up to eight rows, and no more than the page has room for. What is left out
/// is counted under them.
private struct FittingRows<Item: Identifiable, Line: View>: View {
    var items: [Item]
    @ViewBuilder var row: (Item) -> Line
    @Environment(\.dynamicTypeSize) private var typeSize

    private var most: Int { min(items.count, 8) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The page grows instead.
                rows(most)
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach(Array((1...max(most, 1)).reversed()), id: \.self) { rows($0) }
                }
            }
        }
        // Words that end at the margin keep clear of the marks in it.
        .padding(.trailing, Space.row)
    }

    private func rows(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.prefix(count)) { row($0) }
            if items.count > count {
                Text("\(items.count - count) more").type(.sub).monospacedDigit().frame(minHeight: Row.height)
            }
        }
    }
}

// MARK: - The pages

private struct OpeningPage: View {
    var month: RecapMonth
    var width: CGFloat
    var isSeen: Bool

    var body: some View {
        RecapLayout {
            // The newest first, as on the picture at the end.
            PhotoCollage(count: month.photos.count, width: width, gutter: Space.half) { index, size, radius in
                MomentPhoto(moment: month.photos[index], place: month.title, radius: radius)
                    .frame(width: size.width, height: size.height)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.half) {
                Text(month.title).type(.title).accessibilityIdentifier("recap-title")
                Figure(number: month.recap.visitCount, noun: "visit", isSeen: isSeen)
                    .accessibilityIdentifier("recap-visits")
                Figure(number: month.recap.placeCount, noun: "place", isSeen: isSeen)
                    .accessibilityIdentifier("recap-places")
            }
        }
    }
}

private struct NewPlacesPage: View {
    var month: RecapMonth
    var width: CGFloat
    var isSeen: Bool

    var body: some View {
        RecapLayout {
            photos
            Figure(number: month.newPlaces.count, noun: "new place", isSeen: isSeen)
                .accessibilityIdentifier("recap-new")
            FittingRows(items: month.newPlaces) { found in
                PlaceLine(symbol: found.place.category.symbol, name: found.place.name, detail: found.place.neighbourhood, isStacked: true)
            }
        }
    }

    /// Up to three of them side by side. One alone is as large as the first
    /// photo of the opening page.
    @ViewBuilder
    private var photos: some View {
        let shown = month.newPlaces.filter { $0.moment != nil }.prefix(3)
        if !shown.isEmpty {
            let gutter = Space.half, count = CGFloat(max(shown.count, 2))
            let side = shown.count == 1 ? (width * 2 + gutter) / 3 : (width - gutter * (count - 1)) / count
            HStack(spacing: gutter) {
                ForEach(shown) { found in
                    if let moment = found.moment {
                        MomentPhoto(moment: moment, place: found.place.name, radius: shown.count == 1 ? Radius.photo : Radius.thumbnail)
                            .frame(width: side, height: side * 4 / 3)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct TopPlacesPage: View {
    var month: RecapMonth
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var photoWidth: CGFloat = 96

    var body: some View {
        RecapLayout {
            // Nowhere twice is no ranking.
            Headline(text: month.top.contains { $0.visitCount > 1 } ? "Most visited" : "Where you went")
                .accessibilityIdentifier("recap-top")
            VStack(alignment: .leading, spacing: Space.medium) {
                ForEach(month.top) { top in
                    HStack(spacing: Space.medium) {
                        Group {
                            if let moment = top.moment {
                                MomentPhoto(moment: moment, place: top.place.name, radius: Radius.thumbnail)
                            } else {
                                // Never photographed: what kind of place it is, in the photos' column.
                                Image(systemName: top.place.category.symbol)
                                    .type(.title)
                                    .fontWeight(.light)
                                    .foregroundStyle(Color.secondaryInk)
                                    .frame(maxWidth: .infinity, minHeight: Row.height)
                            }
                        }
                        .frame(width: min(photoWidth, 132))
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(top.place.name).fontWeight(.semibold).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            Facts(detail(top)).type(.sub).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("recap-top-place")
                }
            }
        }
    }

    /// "3 visits · Mylapore"
    private func detail(_ top: RecapMonth.Top) -> [String?] {
        [RecapMonth.count(top.visitCount, "visit"), top.place.neighbourhood]
    }
}

private struct AreasPage: View {
    var month: RecapMonth
    var isSeen: Bool

    var body: some View {
        RecapLayout {
            Figure(number: month.areas.count, noun: "neighbourhood", isSeen: isSeen)
                .accessibilityIdentifier("recap-areas")
            FittingRows(items: month.areas) { area in
                FigureRow(name: area.name, figure: RecapMonth.count(area.visitCount, "visit"))
                    .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct StampsPage: View {
    var month: RecapMonth
    var isSeen: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecapLayout {
            Figure(number: month.stamps.count, noun: "stamp", isSeen: isSeen)
                .accessibilityIdentifier("recap-stamps")
            FittingRows(items: Array(month.stamps.enumerated()).map(Numbered.init)) { item in
                let words = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
                HStack(spacing: Space.medium) {
                    StampMark(kind: item.earned.stamp.kind)
                        // Here the stamps are the picture. The mark is sized by the text
                        // size, so this draws it at about 46 pt whatever that is.
                        .dynamicTypeSize(.accessibility2)
                        .lands(isSeen, after: item.index)
                    words {
                        Text(item.earned.place.name)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.earned.stamp.kind == .firstVisit ? "First visit" : "Regular").type(.sub)
                    }
                }
                .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
                .frame(minHeight: 72)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("recap-stamp")
            }
        }
    }

    private struct Numbered: Identifiable {
        var index: Int
        var earned: RecapMonth.Earned

        var id: String { earned.id }

        init(_ pair: (offset: Int, element: RecapMonth.Earned)) {
            index = pair.offset
            earned = pair.element
        }
    }
}

/// The one figure from the ledger. It stays on this iPhone, and says so.
private struct CostPage: View {
    var month: RecapMonth

    var body: some View {
        RecapLayout {
            VStack(alignment: .leading, spacing: Space.half) {
                // Only what stands behind a visit. A payment without a place isn't in it.
                Text("Your visits cost").type(.title)
                // A total: it stands there and never counts up.
                Text(month.spent.confirmed.formatted())
                    .type(.display)
                    .monospacedDigit()
                    .shrinksToFit(.display)
                    .accessibilityIdentifier("recap-cost")
                if month.spent.awaiting.minorUnits > 0 {
                    Text("\(month.spent.awaiting.formatted()) awaiting").type(.sub).monospacedDigit()
                }
            }
            Label("Only you", systemImage: "lock")
                .type(.sub)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Only you")
                .accessibilityIdentifier("recap-private")
        }
    }
}

private struct SharePage: View {
    var content: RecapPoster.Content
    var poster: UIImage?
    var file: URL?

    var body: some View {
        VStack(spacing: Space.large) {
            Group {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFit()
                } else {
                    Color.surfaceRaised.aspectRatio(RecapPoster.size.width / RecapPoster.size.height, contentMode: .fit)
                }
            }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            // The picture is white. On a white page a hairline says where it ends.
            .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
            .frame(maxHeight: .infinity)
            .accessibilityElement()
            .accessibilityLabel(content.words.joined(separator: ", "))
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(poster == nil ? "recap-poster-loading" : "recap-poster")
            if let file, let poster {
                ShareLink(item: file, preview: SharePreview(content.title, image: Image(uiImage: poster))) {
                    WideLabel("Share")
                }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("recap-share")
            } else {
                // Keeps the picture where it will be once the button is there.
                WideLabel("Share").hidden().accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - A stamp landing

private extension View {
    /// Pressed on once, when its page first comes in front: a little large and
    /// askew, then flat. Under Reduce Motion it only fades in.
    func lands(_ hasLanded: Bool, after index: Int) -> some View {
        modifier(Landing(hasLanded: hasLanded, index: index))
    }
}

private struct Landing: ViewModifier {
    var hasLanded: Bool
    var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Press {
        var scale: CGFloat = 1
        var turn: Double = 0
    }

    /// One after the other, and all down within the time a sequence may take.
    private var wait: Double { min(Double(index) * 0.06, 0.24) }

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: Press(), trigger: hasLanded && !reduceMotion) { view, press in
                view.scaleEffect(press.scale).rotationEffect(.degrees(press.turn))
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.4, duration: 0.01 + wait)
                    SpringKeyframe(1, duration: 0.35, spring: Motion.landing)
                }
                KeyframeTrack(\.turn) {
                    LinearKeyframe(-8, duration: 0.01 + wait)
                    SpringKeyframe(0, duration: 0.35, spring: Motion.landing)
                }
            }
            .opacity(hasLanded ? 1 : 0)
            .animation(Motion.gentle(Motion.fade, reduceMotion: reduceMotion).delay(reduceMotion ? 0 : wait), value: hasLanded)
    }
}
