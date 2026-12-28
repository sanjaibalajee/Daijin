import DaijinCore
import MapKit
import SwiftUI

/// A place, over the map, at three heights. Low: its name, where and what it
/// is, how often, what was spent, and the three things to do there. Middle: the
/// photos, friends, the last visits. Full: every visit.
///
/// The order is the same wherever there is something to show: what to do, why
/// the cat picked it, what waits there, the photos, friends, the visits.
///
/// A place the user has never been to shows its name, what to do, and the
/// friends who have been.
struct PlaceSheet: View {
    var map: MapModel
    @Environment(AppModel.self) private var app

    var body: some View {
        if let place = map.place {
            // A note that waits here is seen at once, so the sheet opens halfway for it too.
            let isFriends = map.placeIsFriends || !app.social.notes(waitingAt: place).isEmpty
            PlaceCard(place: place, wasVisited: map.placeIsVisited, isFriends: isFriends, map: map)
                // Another place is another card: nothing of the last one stays.
                .id(place.id)
                .presentationBackgroundInteraction(.enabled)
                .presentationDragIndicator(.visible)
        }
    }
}

private struct PlaceCard: View {
    var place: Place
    /// What the map knew when the sheet opened, so it opens at the right height.
    var wasVisited: Bool
    /// Opened from a friend's pin: their photos are what it is about.
    var isFriends: Bool
    var map: MapModel
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: Loaded?
    /// A real piece of state: the sheet only follows a height it is handed this way.
    @State private var detent: PresentationDetent
    /// How tall the sheet is right now, also while it is dragged.
    @State private var sheetHeight: CGFloat = 0
    @State private var viewing: PhotoViewing?
    /// The visit whose page is open over the sheet.
    @State private var opened: VisitRef?
    @State private var details: AppleDetails?
    /// Friends have been where the user hasn't, which takes a line of its own.
    @State private var friendsWent = false
    /// Their photos, for a place the user has none of.
    @State private var friendVisits: [FeedItem] = []
    /// Counts the times the place was put on the list, for the hand to feel.
    @State private var saves = 0
    /// What was tapped, until it is under way.
    @State private var deed: PlaceDeed?
    @Namespace private var photos

    private static let recent = 3

    init(place: Place, wasVisited: Bool, isFriends: Bool, map: MapModel) {
        self.place = place
        self.wasVisited = wasVisited
        self.isFriends = isFriends
        self.map = map
        _friendsWent = State(initialValue: isFriends)
        let isPicked = map.catPick?.place == place.id
        _detent = State(initialValue: isFriends || isPicked ? .medium : Self.low(isVisited: wasVisited, isClosed: place.isClosed))
    }

    /// What one read of the two files found. Replaced as a whole.
    private struct Loaded: Equatable {
        var page: PlacePage?
        var payments: [Visit.ID: VisitPayment] = [:]
        var spent = SpendingTotal.zero

        var visits: [Visit] { page?.visits ?? [] }
    }

    private struct LoadKey: Equatable {
        var journal: Int
        var ledger: Int
    }

    /// The lowest height: the header and nothing more. Its size follows from
    /// the text size alone, so the sheet opens at it and never has to adjust.
    private var low: PresentationDetent { Self.low(isVisited: isVisited, isClosed: isClosed, friendsWent: friendsWent) }

    private static func low(isVisited: Bool, isClosed: Bool, friendsWent: Bool = false) -> PresentationDetent {
        isClosed ? .custom(ClosedHeader.self) : isVisited ? .custom(VisitedHeader.self)
            : friendsWent ? .custom(FriendsWentHeader.self) : .custom(UnvisitedHeader.self)
    }
    private var lowHeight: CGFloat { PlaceHeader.height(hasFigures: hasFigures, isClosed: isClosed, friendsWent: friendsWent, typeSize) }

    /// How much of what follows the header shows: none at the lowest height,
    /// all of it a little above.
    private var reveal: Double {
        guard sheetHeight > 0 else { return detent == low ? 0 : 1 }
        return min(1, max(0, (sheetHeight - lowHeight - 4) / 48))
    }
    /// As tall as there is something to show: the cat's pick needs half, friends and visits the whole.
    private var detents: Set<PresentationDetent> {
        if isVisited || isFriends || !friendVisits.isEmpty || !app.social.friends.isEmpty { return [low, .medium, .large] }
        return pick == nil ? [low] : [low, .medium]
    }
    private var isVisited: Bool { loaded.map { !$0.visits.isEmpty } ?? wasVisited }
    /// Shut for good: nothing to go to any more, and all of it still there to look back on.
    private var isClosed: Bool { (loaded?.page?.place ?? place).isClosed }
    /// The header has a line of figures.
    private var hasFigures: Bool { isVisited || isClosed }
    /// The cat picked this place just now.
    private var pick: CatPick? { map.catPick.flatMap { $0.place == place.id ? $0 : nil } }
    private var isFull: Bool { detent == .large }
    @State private var scroll = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.medium) {
                    header
                    if !isClosed {
                        VStack(spacing: 0) {
                            PlaceActions(place: place) { deed = $0 }
                            if friendsWent, !isVisited { BothBeenHere(place: place, isVisited: false) }
                        }
                    }
                }
                .padding(.top, PlaceHeader.top)
                .padding(.bottom, PlaceHeader.bottom)
                .frame(minHeight: lowHeight, alignment: .top)
                if let pick {
                    CatPickLine(pick: pick) { map.pickAnother() }
                        .padding(.top, Space.small)
                        .padding(.bottom, Space.medium)
                        .opacity(reveal)
                        .accessibilityHidden(reveal == 0)
                }
                if !isVisited {
                    VStack(alignment: .leading, spacing: 0) {
                        PlaceWaiting(place: place)
                        if !friendVisits.isEmpty { FriendPhotos(items: friendVisits).padding(.vertical, Space.small) }
                        PlaceBeginning(place: place, isClosed: isClosed)
                    }
                    .padding(.bottom, Space.medium)
                    .opacity(reveal)
                    .accessibilityHidden(reveal == 0)
                }
                if let loaded, isVisited {
                    VStack(alignment: .leading, spacing: 0) {
                        PlaceWaiting(place: place)
                        pictures(loaded).padding(.top, Space.small)
                        BothBeenHere(place: place).padding(.top, Space.small)
                        PlaceBeginning(place: place, isClosed: isClosed)
                        visits(loaded).padding(.top, Space.medium)
                    }
                    .motion(Motion.move, value: isFull)
                    .padding(.top, Space.small)
                    .padding(.bottom, Space.large)
                    // At its lowest the sheet ends with the header. The rest
                    // comes in as it is pulled up, and never peeks from below.
                    .opacity(reveal)
                    .accessibilityHidden(reveal == 0)
                }
            }
            .padding(.horizontal, Space.page)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($scroll)
        // Down at its lowest the header is all there is room for, however far the
        // rest was scrolled. A drag there moves the sheet, and never the words in it.
        .scrollDisabled(detent == low)
        .onChange(of: detent == low) { _, isLow in if isLow { scroll.scrollTo(edge: .top) } }
        .onChange(of: isVisited) { scroll.scrollTo(edge: .top) }
        .followsPhotoViewer(viewing)
        // At full height there is no map left to see through the glass: the page's own light instead.
        .background { Glow(place.category.tint).ignoresSafeArea().opacity(isFull ? 1 : 0).motion(Motion.fade, value: isFull) }
        .groundedSheet()
        .presentationDetents(detents, selection: $detent)
        .holdsSheet(at: $detent, own: low, height: lowHeight, of: detents)
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.height, height: $0.safeAreaInsets.bottom) } action: { size in
            sheetHeight = size.width
            map.canvas.cover(size.width + size.height)
        }
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .sensoryFeedback(Haptic.selection, trigger: isFull)
        .photoViewer($viewing, in: photos)
        .visitSheet($opened)
        .visitUndoBar()
        .does($deed, at: place, page: loaded?.page, kind: details?.category, named: named, kept: { map.show($0) }) { saves += 1 }
        .task(id: LoadKey(journal: app.journalRevision, ledger: app.revision)) { await load() }
        .task { details = await AppleDetails.fetch(for: place) }
        .task(id: app.social.revision) { await lookForFriends() }
        #if DEBUG
        .task(id: loaded == nil) {
            guard let loaded else { return }
            // A height asked for while the sheet is still coming up is ignored.
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { applyDebug(loaded) }
        }
        #endif
        .presentsProblems()
    }

    // MARK: - Low

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(alignment: .top, spacing: Space.small) {
                VStack(alignment: .leading, spacing: PlaceHeader.lead) {
                    Text(place.name)
                        .type(.display)
                        // A long name gets smaller and stays on its line.
                        .shrinksToFit(.display)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("place-name")
                    HStack(spacing: Space.small) {
                        // The line stays while Apple is asked, so nothing jumps when it answers.
                        Text(whereLine.isEmpty ? " " : whereLine).type(.sub).lineLimit(1)
                            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.7 : 1)
                            .accessibilityIdentifier("place-where")
                            .accessibilityHidden(whereLine.isEmpty)
                        // On the short line, so that the name has the long one to itself.
                        HStack(spacing: Space.half) {
                            ForEach(loaded?.page?.stamps ?? []) { StampMark(kind: $0.kind).dynamicTypeSize(...DynamicTypeSize.large) }
                        }
                        .fixedSize()
                        // Taller than the words, they add nothing to the line: the sheet's height is worked out from the words.
                        .frame(height: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: -Space.half) {
                    // Not before the journal has answered: what it offers depends on that.
                    if let loaded {
                        if !isClosed { bookmark(isSaved: loaded.page?.isSaved ?? false) }
                        PlaceMenu(place: place, page: loaded.page) { deed = .anotherDay }
                    }
                    Button { map.close() } label: { PlaceHeaderCircle(symbol: "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("place-close")
                }
                .padding(.trailing, -Space.small)
                .padding(.top, -Space.half)
            }
            if isClosed { closedLine } else if isVisited { figures(loaded ?? Loaded()) }
        }
    }

    /// "Mylapore · Café"
    private var whereLine: String {
        let area = place.neighbourhood ?? details?.area
        let category = place.category == .other ? details?.category : place.category
        return [area, category.flatMap { $0 == .other ? nil : $0.name }].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Closed · 14 visits · 2024–2026"
    private var closedLine: some View {
        Text(loaded?.page?.closedFacts(calendar: app.calendar).joined(separator: " · ") ?? "Closed")
            .monospacedDigit()
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.7)
            .accessibilityIdentifier("place-closed")
    }

    /// "7 visits · Spent here ₹1,240"
    private func figures(_ loaded: Loaded) -> some View {
        let count = loaded.visits.count
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        return line {
            // Until the journal answers the line is there and says nothing.
            Text(self.loaded == nil ? " " : count == 1 ? "1 visit" : "\(count) visits")
                .accessibilityIdentifier(self.loaded == nil ? "place-loading" : "place-visits")
            // Only what the ledger counts. A visit nobody paid for here adds nothing.
            if !loaded.payments.isEmpty, app.showsAmountsOutsideMoney {
                if !typeSize.isAccessibilitySize { Text("·").foregroundStyle(Color.secondaryInk).accessibilityHidden(true) }
                Text(spent(loaded.spent))
                    .monospacedDigit()
                    // The header is as tall as its lines, so this stays one.
                    .lineLimit(1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                    .accessibilityIdentifier("place-spent")
            }
        }
    }

    private func spent(_ total: SpendingTotal) -> String {
        let awaiting = total.awaiting.minorUnits > 0 ? " · \(total.awaiting.formatted()) awaiting" : ""
        return "Spent here \(total.confirmed.formatted())\(awaiting)"
    }

    private func bookmark(isSaved: Bool) -> some View {
        Button { deed = .save } label: { PlaceHeaderCircle(symbol: isSaved ? "bookmark.fill" : "bookmark", tint: isSaved ? .sea : nil) }
            .buttonStyle(.plain)
            .accessibilityLabel("Want to go")
            .accessibilityValue(isSaved ? "Saved" : "Not saved")
            .accessibilityAddTraits(isSaved ? .isSelected : [])
            .accessibilityIdentifier("place-save")
    }

    // MARK: - Middle

    /// The first photo and the newest, where they are weeks apart. At full
    /// height, and for any other place, all of them.
    @ViewBuilder
    private func pictures(_ loaded: Loaded) -> some View {
        if !isFull, let pair = FirstAndLatest(loaded.visits) {
            ThenAndNow(pair: pair, photos: viewed(loaded), viewing: $viewing, namespace: photos).fades()
        } else {
            grid(loaded)
        }
    }

    /// Three upright photos to a row: one row until the sheet is at full height.
    @ViewBuilder
    private func grid(_ loaded: Loaded) -> some View {
        let all = viewed(loaded)
        let shown = isFull ? all : Array(all.prefix(3))
        if !shown.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
                ForEach(shown) { photo in
                    Button {
                        viewing = PhotoViewing(photos: all, first: photo.id)
                    } label: {
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                    }
                    .buttonStyle(.plain)
                    .photoSource(photo.id, in: photos)
                    .accessibilityLabel("Photo, \(photo.time.formatted(.dateTime.day().month(.wide)))")
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("place-photo")
                    .fades()
                }
            }
        }
    }

    private func viewed(_ loaded: Loaded) -> [ViewedPhoto] {
        loaded.visits.compactMap { visit in
            visit.moment.map {
                ViewedPhoto(
                    id: visit.id, moment: $0, place: place.name, time: visit.shownStart, note: visit.note,
                    area: place.neighbourhood, amount: app.showsAmountsOutsideMoney ? loaded.payments[visit.id]?.besideAPhoto : nil
                )
            }
        }
    }

    // MARK: - Visits

    private func visits(_ loaded: Loaded) -> some View {
        let all = loaded.visits
        let shown = isFull ? all : Array(all.prefix(Self.recent))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Visits").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.medium)
                if !isFull, all.count > shown.count {
                    Button { detent = .large } label: {
                        Text("All \(all.count)")
                            .foregroundStyle(Color.secondaryInk)
                            .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("All \(all.count) visits")
                    .accessibilityIdentifier("place-all-visits")
                }
            }
            .frame(minHeight: Row.target)
            ForEach(shown) { visit in
                let line = VisitLine(
                    visit: visit, start: visit.shownStart, payment: loaded.payments[visit.id], showsAmount: app.showsAmountsOutsideMoney, now: app.now
                )
                Button { opened = VisitRef(id: visit.id) } label: { line }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(line.spoken)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the visit")
                    .accessibilityIdentifier("place-visit")
                    .fades()
            }
        }
    }

    // MARK: - Doing

    /// Makes room for the friends' line where the sheet has only its lowest height.
    private func lookForFriends() async {
        let went = await !app.social.companions(at: place).isEmpty
        let visits = await app.social.friendVisits(at: place)
        guard !Task.isCancelled else { return }
        friendVisits = visits
        guard went != friendsWent else { return }
        let wasLow = detent == low
        friendsWent = went
        if wasLow { detent = low }
    }

    private func load() async {
        guard let journal = app.journal, let ledger = app.store else { return }
        do {
            var next = Loaded(page: try await journal.placePage(place.id))
            if !next.visits.isEmpty {
                // The journal names the visits; the ledger says what they cost.
                let ids = next.visits.map(\.id)
                next.payments = try await ledger.visitPayments(for: ids)
                next.spent = try await ledger.visitSpending(for: ids)
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // Removed from the journal, it is no place any more.
            if loaded?.page != nil, next.page == nil, place.isAddedByUser { return map.close() }
            // Shut or open again, the header is another height, and the sheet goes along.
            let wasLow = detent == low
            loaded = next
            if wasLow { detent = low }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "This place couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// The place as it enters the journal: never under a name that only stands
    /// in for the real one. Says so when that isn't known.
    private func named() async -> Place? {
        guard await map.nameChosen(), let place = map.place, place.id == self.place.id else {
            app.problem = "Daijin doesn’t know that place yet. Try again when you’re online."
            return nil
        }
        return place
    }

    #if DEBUG
    private func applyDebug(_ loaded: Loaded) {
        guard !loaded.visits.isEmpty else { return }
        switch MapDebug.detent {
        case "medium": detent = .medium
        case "large": detent = .large
        default: break
        }
        let all = viewed(loaded)
        if MapDebug.opensPhoto, let first = all.first { viewing = PhotoViewing(photos: all, first: first.id) }
    }
    #endif
}

/// The measures of the sheet's header, from which its lowest height follows.
enum PlaceHeader {
    /// Room for the grabber.
    static let top = Space.large
    static let bottom = Space.medium
    /// Between the name and the line under it.
    static let lead: CGFloat = 2

    static func height(hasFigures: Bool, isClosed: Bool = false, friendsWent: Bool = false, _ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        func line(_ style: UIFont.TextStyle) -> CGFloat { ceil(UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight) }
        let name = line(.largeTitle) + lead + line(.subheadline)
        // How often and what was spent, side by side or stacked.
        let figures = hasFigures ? Space.small + line(.body) * (typeSize.isAccessibilitySize ? 2 : 1) : 0
        let actions = isClosed ? 0 : Space.medium + PlaceActions.height(typeSize)
        // Large words wrap: "Asha and 2 friends have been here".
        let friends = hasFigures || !friendsWent ? 0 : Space.small + max(Row.target, line(.body) * (typeSize.isAccessibilitySize ? 3 : 1))
        return top + name + figures + actions + friends + bottom
    }
}

private struct VisitedHeader: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { PlaceHeader.height(hasFigures: true, context.dynamicTypeSize) }
}

private struct ClosedHeader: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { PlaceHeader.height(hasFigures: true, isClosed: true, context.dynamicTypeSize) }
}

private struct UnvisitedHeader: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { PlaceHeader.height(hasFigures: false, context.dynamicTypeSize) }
}

private struct FriendsWentHeader: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { PlaceHeader.height(hasFigures: false, friendsWent: true, context.dynamicTypeSize) }
}

/// One visit: the day, what was had, and what it cost, with a check when a
/// payment stands behind it. The row opens the visit's page.
private struct VisitLine: View {
    var visit: Visit
    /// By the clock there.
    var start: Date
    var payment: VisitPayment?
    var showsAmount: Bool
    var now: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var dayWidth: CGFloat = 64

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        layout {
            Text(day)
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : dayWidth, alignment: .leading)
            Text(what)
                .type(.sub)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if payment != nil {
                HStack(spacing: Space.half) {
                    Image(systemName: "checkmark").font(TextRole.stamp.font).accessibilityHidden(true)
                    if showsAmount, let amount = payment?.besideAPhoto { Text(amount).monospacedDigit() }
                }
                .type(.sub)
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
    }

    /// "13 Dec", with the year once it isn't this one.
    private var day: String {
        let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let isThisYear = Calendar.current.isDate(start, equalTo: now, toGranularity: .year)
        return start.formatted(isThisYear ? format : format.year(.twoDigits))
    }

    /// What was had, or how the visit came to be here.
    private var what: String {
        visit.note.isEmpty ? (visit.moment != nil ? "Photo" : payment != nil || visit.origin == .payment ? "Paid" : "Was here") : visit.note
    }

    /// What VoiceOver says for the row, which is a button into the visit.
    var spoken: String {
        [start.formatted(.dateTime.day().month(.wide).year()), what == "Paid" ? nil : what, showsAmount ? payment?.spoken : payment.map { _ in "paid" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What Apple says about a place found through its search. Asked for again
/// each time the place is shown and never kept: only the place's identifier is.
struct AppleDetails: Equatable {
    var area: String?
    var category: PlaceCategory?

    static func fetch(for place: Place) async -> AppleDetails? {
        guard place.neighbourhood == nil || place.category == .other, let raw = place.appleID,
              let identifier = MKMapItem.Identifier(rawValue: raw),
              let item = try? await MKMapItemRequest(mapItemIdentifier: identifier).mapItem else { return nil }
        return AppleDetails(item)
    }

    init(_ item: MKMapItem) {
        if #available(iOS 26, *) {
            area = item.addressRepresentations?.cityWithContext ?? item.address?.shortAddress
        } else {
            area = item.placemark.subLocality ?? item.placemark.locality
        }
        category = switch item.pointOfInterestCategory {
        case .cafe?: .cafe
        case .restaurant?: .restaurant
        case .bakery?: .bakery
        case .brewery?: .brewery
        case .nightlife?, .winery?: .bar
        default: nil
        }
    }
}

