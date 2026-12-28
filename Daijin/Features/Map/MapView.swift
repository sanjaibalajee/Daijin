import DaijinCore
import MapKit
import SwiftUI

/// The first tab: the city with every place the user has been to or wants to
/// go, the cat on the last one, and the way into search, profile and capture.
struct MapView: View {
    @Environment(AppModel.self) private var app
    @State private var map: MapModel?
    /// What was asked for, still known once its sheet has closed.
    @State private var asked: HearingAsk?
    /// The user went from there to Review, and Friends waits until they are done.
    @State private var isInvitationHeld = false

    private var isReviewing: Bool { app.tab == .money && !app.moneyPath.isEmpty }

    var body: some View {
        ZStack {
            if let map {
                MapScreen(map: map)
            } else {
                Color.ground.ignoresSafeArea()
            }
        }
        // The canvas is made once and not with every redraw of the tabs.
        .onAppear { if map == nil { map = MapModel(app: app) } }
        // Here and not on its card, which goes once something is set up. The first launch asks for it too.
        .sheet(item: Bindable(app).hearingAsk, onDismiss: hearingClosed) { ask in
            HearingSheet(opensOn: ask.way) {
                app.hearingAsk = nil
                app.openReview()
            }
        }
        .onChange(of: app.hearingAsk, initial: true) { _, ask in if let ask { asked = ask } }
        .onChange(of: isReviewing) { _, isReviewing in
            guard !isReviewing, isInvitationHeld else { return }
            isInvitationHeld = false
            // Another tab was their own choice. The invitation waits in Friends.
            if app.tab == .money { app.showInvitation() }
        }
    }

    private func hearingClosed() {
        defer { asked = nil }
        guard asked?.isBeforeInvitation == true else { return }
        if isReviewing { isInvitationHeld = true } else if app.tab == .map { app.showInvitation() }
    }
}

private struct MapScreen: View {
    @Bindable var map: MapModel
    @Environment(AppModel.self) private var app
    @State private var wantsLocation = false
    @State private var isLocationOff = false

    private struct LoadKey: Equatable {
        var journal: Int
        var day: Date
    }

    private struct FriendsKey: Equatable {
        var friends: Int
        var phase: SocialModel.Phase
    }

    private struct RoundKey: Equatable {
        var journal: Int
        var friends: Int
        var day: Date
        var isOpening: Bool
    }

    var body: some View {
        // The map runs under the status bar and the tab bar, and is told where
        // they and the controls are, so Apple's credit stays readable.
        GeometryReader { screen in
            MapCanvasView(canvas: map.canvas, margins: margins(in: screen.safeAreaInsets))
                .ignoresSafeArea()
        }
        .overlay { MapChrome(map: map, locate: locate) }
        .overlay { CatLooking(isOut: map.isCatLooking) }
        // The sheet is glass, and the bar would show through its foot.
        .toolbarVisibility(map.sheet == .place || map.sheet == .round ? .hidden : .automatic, for: .tabBar)
        .sheet(item: $map.sheet, onDismiss: map.sheetGone) { sheet in
            switch sheet {
            case .place: PlaceSheet(map: map)
            case .round: RoundSheet(map: map)
            case .search:
                PlacePicker(
                    title: "Search", purpose: .look, city: map.city, town: map.town, known: map.known, near: map.centre,
                    friends: map.friendPlaces, around: map.nearbyPins.map(\.place), onTown: { map.choose($0) }, onCatPick: { map.letTheCatPick() }
                ) { map.show($0) }
                    .grows(from: .search)
            case .town: TownFinder(chosen: map.town?.id) { map.live(in: $0) }
            case .profile: ProfileView(city: map.city, town: map.town).grows(from: .profile)
            }
        }
        .onChange(of: map.sheet) { map.sheetChanged() }
        .task(id: LoadKey(journal: app.journalRevision, day: app.calendar.startOfDay(for: app.now))) {
            await map.load()
            showAsked()
            startAskedRound()
        }
        .task(id: RoundKey(journal: app.journalRevision, friends: app.social.revision, day: app.calendar.startOfDay(for: app.now), isOpening: app.social.phase == .opening)) {
            await app.round.load()
            map.stickAgain()
            startAskedRound()
        }
        // Friends' news, on its own: the journal needn't be read again for it.
        .task(id: FriendsKey(friends: app.social.revision, phase: app.social.phase)) { await map.loadFriends() }
        // Gone to a friend's page, or to a visit: nothing stays open over the other tab.
        .onChange(of: app.tab) { _, tab in if tab != .map, map.sheet == .place || map.sheet == .round { map.close() } }
        .onChange(of: app.wantsRound) { startAskedRound() }
        .onChange(of: app.placeToShow) { showAsked() }
        .onChange(of: app.townToShow) { showAsked() }
        .onChange(of: app.wantsCatPick) {
            guard app.wantsCatPick else { return }
            app.wantsCatPick = false
            map.letTheCatPick()
        }
        .onChange(of: app.locator.access, initial: true) { _, access in
            guard access == .allowed, !app.locator.isPretending else { return }
            map.canvas.showUser()
            if wantsLocation {
                wantsLocation = false
                map.locate()
            }
        }
        .alert("Location is off for Daijin", isPresented: $isLocationOff) {
            Button("Open Settings") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(settings) }
            }
            Button("Not now", role: .cancel) {}
        }
        .sensoryFeedback(Haptic.selection, trigger: map.selections)
        .sensoryFeedback(Haptic.cat, trigger: map.catLandings)
    }

    /// Room for the top row of controls, and the bottom one above the tab bar.
    private func margins(in safeArea: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: safeArea.top + Row.target + Space.medium + (map.filters.count > 1 ? Row.target + Space.small : 0),
            leading: Space.page,
            bottom: safeArea.bottom + max(MapChrome.captureSide, map.footHeight) + Space.medium,
            trailing: Space.page
        )
    }

    /// Location is asked for here and nowhere earlier.
    private func locate() {
        switch app.locator.access {
        case .allowed: map.locate()
        case .unknown:
            wantsLocation = true
            Task {
                await app.locator.askToBeFound()
                // Allowed some other day, the map stays where it is then.
                if app.locator.access != .allowed { wantsLocation = false }
            }
        case .refused: isLocationOff = true
        }
    }

    /// The reminder was tapped. Before the round is known, this comes round again.
    private func startAskedRound() {
        guard app.wantsRound, map.hasOpened, app.round.loaded == app.ledger else { return }
        app.wantsRound = false
        // It is about the user's own day. With nothing left of it there is only the map.
        if !app.isDemo { map.beginRound() }
    }

    /// Another tab asked for a place, or a debug launch did.
    private func showAsked() {
        // Before the map has opened, this comes round again.
        if map.hasOpened, let id = app.placeToShow {
            app.placeToShow = nil
            Task { await map.show(id) }
        }
        if map.hasOpened, let town = app.townToShow {
            app.townToShow = nil
            map.choose(town)
        }
        #if DEBUG
        guard !MapDebug.isSpent else { return }
        MapDebug.isSpent = true
        if let name = UserDefaults.standard.string(forKey: "mapPlace") { map.show(named: name) }
        if let name = TravelDebug.mapTown, let town = map.towns.first(where: { $0.name == name }) { map.choose(town) }
        if MapDebug.asksTheCat {
            Task {
                try? await Task.sleep(for: .seconds(2))
                map.letTheCatPick()
            }
        }
        switch UserDefaults.standard.string(forKey: "mapSheet") {
        case "search": map.open(.search)
        case "profile": map.open(.profile)
        case "town": map.open(.town)
        case "round":
            // With friends' visits in it, `-roundStop 2` stops along.
            Task {
                try? await Task.sleep(for: .seconds(2))
                map.beginRound()
                for _ in 0..<UserDefaults.standard.integer(forKey: "roundStop") { map.nextStop() }
            }
        default: break
        }
        #endif
    }
}

#if DEBUG
/// Debug launch arguments for looking at a screen without tapping there:
/// `-mapCity bengaluru` or an Indian town such as `Pune`, `-mapSpan 1500` (metres across), `-mapPlace "Kaapi Kadai"`,
/// `-mapDetent medium|large`, `-mapPhoto 1`, `-mapSheet search|profile|round|town`, `-mapQuery text`,
/// `-mapFriend 1` or a name (a place only friends have been to), `-mapCatPick 1` (the cat picks from
/// Want to go), `-mapPairAt 0.4` (the first photo and the one a finger that far across would show).
/// `-mapWasHere 1` (with `mapPlace`, asks when the user was there).
/// `-mapPlace "Adyar Brew Works"` is the sample's place that shut.
enum MapDebug {
    /// They apply to the first map of a launch only.
    static var isSpent = false
    static var isFriendSpent = false
    static var isWasHereSpent = false
    static var saysWasHere: Bool { UserDefaults.standard.bool(forKey: "mapWasHere") }
    static var friend: String? { UserDefaults.standard.string(forKey: "mapFriend") }
    static var detent: String? { UserDefaults.standard.string(forKey: "mapDetent") }
    static var opensPhoto: Bool { UserDefaults.standard.bool(forKey: "mapPhoto") }
    static var asksTheCat: Bool { UserDefaults.standard.bool(forKey: "mapCatPick") }
    static var pairAt: Double? { UserDefaults.standard.object(forKey: "mapPairAt") == nil ? nil : UserDefaults.standard.double(forKey: "mapPairAt") }
    static var query: String { UserDefaults.standard.string(forKey: "mapQuery") ?? "" }
}
#endif
