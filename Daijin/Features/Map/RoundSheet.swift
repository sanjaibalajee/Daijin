import DaijinCore
import SwiftUI

/// Today's round over the map: one stop at a time, while the map flies to it.
struct RoundSheet: View {
    var map: MapModel
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                if let stop = app.round.current {
                    page(stop).id(stop.id).fades()
                }
                if !typeSize.isAccessibilitySize { next }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.large)
            .padding(.bottom, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Large words scroll, and the way on stays in reach.
        .safeAreaInset(edge: .bottom) { if typeSize.isAccessibilitySize { next.padding(.horizontal, Space.page) } }
        .motion(Motion.fade, value: app.round.index)
        .groundedSheet()
        .presentationDetents(typeSize.isAccessibilitySize ? [.medium, .large] : [.height(height)])
        .presentationBackgroundInteraction(.enabled)
        .presentationDragIndicator(.visible)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: { map.canvas.cover($0) }
        .sensoryFeedback(Haptic.selection, trigger: app.round.index)
        .presentsProblems()
    }

    private var next: some View {
        WideButton(app.round.isLast ? "Done" : "Next") { map.nextStop() }
            .accessibilityIdentifier("round-next")
    }

    @ViewBuilder
    private func page(_ stop: DailyRound.Stop) -> some View {
        switch stop {
        case .visit(let item): if let quiet = app.round.quiet, app.round.isEarlier(item) { EarlierStop(quiet: quiet) } else { VisitStop(item: item) }
        case .memory(let visit, let place, let ago): MemoryStop(visit: visit, place: place, ago: ago)
        case .pick(let pick): PickStop(pick: pick) { await map.anotherToday() }
        }
    }
}

/// A photo with its words beside it, or above them when the words are large.
private struct StopLayout<Picture: View, Words: View>: View {
    @ViewBuilder var picture: Picture
    @ViewBuilder var words: Words
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.medium))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.medium))
        layout {
            picture.frame(width: 138)
            VStack(alignment: .leading, spacing: Space.half) { words }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The name of a stop's place, and where it is.
private struct StopName: View {
    var name: String
    var detail: [String?]

    var body: some View {
        Text(name)
            .type(.title)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("round-place")
        Facts(detail).type(.sub)
    }
}

private struct VisitStop: View {
    var item: FeedItem
    @Environment(AppModel.self) private var app
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    var body: some View {
        // The feed's own copy says whether a paw was just given.
        let item = app.social.weeks.lazy.flatMap(\.items).first { $0.id == self.item.id } ?? self.item
        let spot = SharedSpot(item), facts = app.social.facts(spot)
        StopLayout {
            if let moment = item.moment {
                Button { viewing = PhotoViewing(photos: app.viewed([item]), first: item.photoID) } label: { MomentPhoto(moment: moment, place: facts.name) }
                    .buttonStyle(.plain)
                    .photoSource(item.photoID, in: photos)
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("round-photo")
            }
        } words: {
            Button { app.social.show(item.author) } label: {
                HStack(spacing: Space.small) {
                    PersonMark(item.author.displayName, picture: item.author.avatarPath, side: 28)
                    Text(item.author.firstName).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
            }
            .buttonStyle(PressableStyle())
            // In line with the top of the photo.
            .padding(.top, -Space.small)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens their page")
            .accessibilityIdentifier("round-friend")
            StopName(name: facts.name, detail: [item.visit.note, facts.area])
            Text(app.friendlyTime(item.visit.visitedAt)).type(.sub)
            VisitActions(item: item, place: facts.name).padding(.leading, -11)
        }
        .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
        .photoViewer($viewing, in: photos)
    }
}

/// Nothing new came for days: somewhere a friend has been, or a table the user
/// shared with them, and one thing to do about it.
private struct EarlierStop: View {
    var quiet: QuietDay
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var viewing: PhotoViewing?
    @State private var page: TogetherRoute?
    /// Tapped here, before the visit itself says so.
    @State private var wants: Bool?
    @State private var saves = 0
    @Namespace private var photos

    private var item: FeedItem { quiet.item }

    var body: some View {
        let spot = SharedSpot(item), facts = app.social.facts(spot)
        VStack(alignment: .leading, spacing: Space.medium) {
            StopLayout {
                if let moment = item.moment {
                    Button { viewing = PhotoViewing(photos: app.viewed([item]), first: item.photoID) } label: { MomentPhoto(moment: moment, place: facts.name) }
                        .buttonStyle(.plain)
                        .photoSource(item.photoID, in: photos)
                        .accessibilityHint("Opens the photo")
                        .accessibilityIdentifier("round-photo")
                }
            } words: {
                Button { app.social.show(item.author) } label: {
                    VStack(alignment: .leading, spacing: Space.small) {
                        PersonMark(item.author.displayName, picture: item.author.avatarPath, side: 28)
                        Text(EarlierWords.here(item.author.firstName, isTogether: quiet.kind == .table, item.visit.visitedAt, now: app.social.clock, calendar: app.calendar))
                            .fontWeight(.semibold)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens their page")
                .accessibilityIdentifier("round-earlier")
                StopName(name: facts.name, detail: [item.visit.note, facts.area])
            }
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.small))
            row {
                // The user has been to a table they shared.
                if quiet.kind == .place {
                    Button { want() } label: {
                        Label("Want to go", systemImage: isWanted ? "bookmark.fill" : "bookmark")
                            .swapsSymbol(isWanted)
                            .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                    }
                    .accessibilityValue(isWanted ? "Saved" : "Not saved")
                    .accessibilityHint("Your friend sees that you want to go")
                    .accessibilityIdentifier("round-want")
                }
                Button { page = .newPlan(PlanStart(friends: [item.author.id], spots: [TogetherPlace(item)])) } label: {
                    Label("Plan it", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity, minHeight: Row.target - 14)
                }
                .accessibilityIdentifier("round-plan")
            }
            .buttonStyle(.quietCapsule)
            .fontWeight(.medium)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
        .photoViewer($viewing, in: photos)
        .togetherSheet($page)
    }

    private var isWanted: Bool { wants ?? item.isWantedByMe }

    private func want() {
        let isOn = !isWanted
        wants = isOn
        Task {
            if await app.social.setWant(isOn, on: item) { if isOn { saves += 1 } } else { wants = !isOn }
        }
    }
}

private struct MemoryStop: View {
    var visit: Visit
    var place: Place
    var ago: String
    @State private var viewing: PhotoViewing?
    @State private var opened: VisitRef?
    @Namespace private var photos

    var body: some View {
        StopLayout {
            if let moment = visit.moment {
                Button { open(moment) } label: { MomentPhoto(moment: moment, place: place.name) }
                    .buttonStyle(.plain)
                    .photoSource(visit.id, in: photos)
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("round-photo")
            }
        } words: {
            Button { opened = VisitRef(id: visit.id) } label: {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(ago).fontWeight(.semibold)
                    StopName(name: place.name, detail: [visit.note, place.neighbourhood])
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Opens the visit")
            .accessibilityIdentifier("round-memory")
        }
        .photoViewer($viewing, in: photos)
        .visitSheet($opened)
    }

    private func open(_ moment: Moment) {
        let photo = ViewedPhoto(id: visit.id, moment: moment, place: place.name, time: visit.shownStart, note: visit.note, area: place.neighbourhood)
        viewing = PhotoViewing(photos: [photo], first: visit.id)
    }
}

private struct PickStop: View {
    var pick: DailyRound.Pick
    var another: () async -> Void
    @Environment(AppModel.self) private var app
    @State private var isAsking = false
    @State private var isSaved = false
    @State private var saves = 0
    /// The reminder was off when the page came up. Turned on here, its switch stays to be seen.
    @State private var offersReminder = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var place: Place { pick.place }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            HStack(alignment: .top, spacing: Space.medium) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text("The cat’s pick").fontWeight(.semibold)
                    StopName(name: place.name, detail: [place.neighbourhood, place.category == .other ? nil : place.category.name])
                    if let why = pick.words(from: position) { Text(why).accessibilityIdentifier("round-why") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { PickCat(place: place).frame(width: 96) }
            }
            VStack(spacing: Space.small) {
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.small))
                row {
                    Button { Task { await save() } } label: {
                        Label("Want to go", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                            .swapsSymbol(isSaved)
                            .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                    }
                    .accessibilityValue(isSaved ? "Saved" : "Not saved")
                    .accessibilityIdentifier("round-save")
                    DirectionsButton(coordinate: place.coordinate, name: place.name) {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond")
                            .frame(maxWidth: .infinity, minHeight: Row.target - 14)
                    }
                }
                .buttonStyle(.quietCapsule)
                .fontWeight(.medium)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                if pick.hasMore {
                    Button("Another") { ask() }
                        .buttonStyle(.quietCapsule(.leaf))
                        .fontWeight(.medium)
                        .disabled(isAsking)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHint("The cat picks another place for today")
                        .accessibilityIdentifier("round-another")
                }
                BothBeenHere(place: place, isVisited: false)
                // Asked for here, where it is plain what it would say.
                if offersReminder {
                    NoticeToggle("Tell me each day", isOn: app.round.reminder.setting.isOn) { await app.round.reminder.turn(on: $0) }
                    .followsNoticePermission()
                    .frame(minHeight: Row.target)
                    .accessibilityIdentifier("round-remind")
                    if app.permission.isDenied { NotificationsOff() }
                }
            }
        }
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .onAppear { offersReminder = !app.isDemo && !app.round.reminder.setting.isOn }
        .task(id: app.journalRevision) { isSaved = (try? await app.journal?.savedPlaces().contains { $0.id == place.id }) ?? false }
    }

    /// Where the user is, as far as iOS may say.
    private var position: Coordinate? { app.locator.access == .allowed ? app.locator.lastKnown : nil }

    private func ask() {
        isAsking = true
        Task {
            await another()
            isAsking = false
        }
    }

    private func save() async {
        if isSaved { await app.noLongerWantToGo(place.id) } else if await app.wantToGo(place) { saves += 1 }
    }
}

extension DailyRound.Pick {
    /// "Asha went · 1.2 km". The distance only while the place is around here.
    func words(from position: Coordinate? = nil) -> String? {
        let reason: String? = switch why {
        case .friend(let name): "\(name) went"
        case .saved: "You saved it"
        case .known: "Well known in \(place.neighbourhood ?? place.city?.name ?? "town")"
        case nil: nil
        }
        let metres = position.map { $0.distance(to: place.coordinate) }.flatMap { $0 < 50_000 ? $0 : nil }
        let words = [reason, metres.map(PlacePicker.far)].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
}

/// The cat already having what the place is for: another dish each day, and
/// on a festival what the day is for.
private struct PickCat: View {
    var place: Place

    var body: some View {
        switch CatToday(at: place, on: .now) {
        case .still(let art): CatView(pose: art)
        case .moving(let clip): CatMotion(clip)
        }
    }
}

/// The way into today's round, above the week. Gone once it was looked at.
struct RoundStrip: View {
    var stops: [DailyRound.Stop]
    var open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.small) {
                mark
                Text(title).fontWeight(.semibold)
                    + Text(detail.map { (visits.count > 1 ? " " : " · ") + $0 } ?? "").foregroundStyle(Color.onGlass)
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .padding(.leading, Space.small)
            .padding(.trailing, Space.medium)
            .frame(minHeight: Row.target)
            .contentShape(.capsule)
            .floatingSurface(isInteractive: true, tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Text(spoken) }
        .accessibilityLabel(spoken)
        .accessibilityHint("Shows it on the map")
        .accessibilityIdentifier("round-strip")
    }

    private var visits: [FeedItem] { stops.compactMap { if case .visit(let item) = $0 { item } else { nil } } }

    @ViewBuilder
    private var mark: some View {
        if !visits.isEmpty {
            PersonMarks(visits.map(\.author), side: 28)
        } else if case .memory(let visit, let place, _) = stops.first, let moment = visit.moment {
            // The photo it is about, small and upright.
            MomentPhoto(moment: moment, place: place.name, radius: Radius.small).frame(width: 27, height: 36).accessibilityHidden(true)
        } else {
            Image(.Cat.sit).resizable().scaledToFit().frame(width: 28, height: 28)
        }
    }

    /// Whose light it is: friends', a memory's or the cat's.
    private var tint: Tint {
        if !visits.isEmpty { return .honey }
        if case .memory = stops.first { return .rose }
        return .leaf
    }

    private var title: String {
        // With the place first: its photo and who took it are behind the tap.
        if let earlier { return app.social.facts(SharedSpot(earlier.item)).name }
        if visits.count == 1 { return visits[0].author.firstName }
        if visits.count > 1 { return "\(visits.count) new" }
        return switch stops.first {
        case .memory(_, _, let ago): ago
        default: "The cat’s pick"
        }
    }

    /// A day nothing new came for.
    private var earlier: QuietDay? { visits.first.map(app.round.isEarlier) == true ? app.round.quiet : nil }

    private var detail: String? {
        if let earlier {
            let who = earlier.kind == .table ? "You and \(earlier.item.author.firstName)" : earlier.item.author.firstName
            return "\(who), \(EarlierWords.when(earlier.item.visit.visitedAt, now: app.social.clock, calendar: app.calendar))"
        }
        if visits.count == 1 { return app.social.facts(SharedSpot(visits[0])).name }
        if visits.count > 1 { return "from friends" }
        return switch stops.first {
        case .memory(_, let place, _): place.name
        case .pick(let pick): pick.place.name
        default: nil
        }
    }

    private var spoken: String { [title, detail].compactMap(\.self).joined(separator: visits.count > 1 ? " " : ", ") }
}
