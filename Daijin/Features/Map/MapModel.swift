import DaijinCore
import MapKit
import Observation

/// What the map screen knows: the city, the pins, what is selected and the
/// week. It owns the canvas and tells it what to show.
@Observable
final class MapModel {
    enum Sheet: Identifiable, Equatable {
        case place
        case search
        case profile
        /// Today's round.
        case round
        /// Any other town.
        case town

        var id: Self { self }
    }

    /// "This week · 5 places · 2 new"
    struct Week: Equatable {
        var places: Int
        var new: Int
    }

    private(set) var city = City.chennai { didSet { nameMap() } }
    /// The map stands over a town that is neither city. `city` is then the last one it stood over.
    private(set) var town: Town? { didSet { nameMap() } }
    /// Where the user has been beside the cities, the newest first.
    private(set) var towns: [Town] = []
    /// What the menu says.
    var name: String { town?.name ?? city.name }
    /// What can be chosen in the menu.
    enum Area: Hashable {
        case city(City), town(Town)
    }

    var area: Area { town.map(Area.town) ?? .city(city) }
    var sheet: Sheet? {
        didSet {
            if sheet != nil { isCovered = true } else if oldValue != nil { expectGone() }
        }
    }
    /// A sheet is up, or still on its way out. One opened over another that is
    /// leaving is now and then never shown, so the next waits in `next`.
    @ObservationIgnored private var isCovered = false
    @ObservationIgnored private var next: Sheet?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// The place whose sheet is open. It may be in no journal yet.
    private(set) var place: Place?
    /// Whether the user has been there, known before its sheet has read anything.
    private(set) var placeIsVisited = false
    /// Opened from a friend's pin, so its sheet comes up with their photos.
    private(set) var placeIsFriends = false
    /// The places only friends went to are on the map. Remembered.
    private(set) var showsFriends: Bool
    /// The one kind of pin that is shown. `nil` shows all of them.
    private(set) var filter: MapFilter?
    /// The kinds there are any of, for the chips.
    private(set) var filters: [MapFilter] = []
    private(set) var week: Week?
    /// Nobody has taken a photo with this journal yet, so the map says how it starts.
    private(set) var awaitsFirstVisit = false
    /// How tall the card at the foot of the map is, which Apple's mark stays clear of.
    var footHeight: CGFloat = 0
    /// Still centred on the user since locate was tapped.
    private(set) var isOnUser = false
    /// Waiting for the iPhone to say where it is.
    private(set) var isSeeking = false
    /// Count up for the hand to feel: a pin picked, the cat landing.
    private(set) var selections = 0
    private(set) var catLandings = 0

    @ObservationIgnored let canvas: MapCanvas
    /// What the cat picked, while its place is open.
    var catPick: CatPick?
    /// The cat is out on the map, looking for a place.
    var isCatLooking = false
    /// Its choice under way.
    @ObservationIgnored var picking: Task<Void, Never>?
    @ObservationIgnored var catPicks = CatPicks(seed: .random(in: .min ... .max))
    /// Where the user is, once they tapped locate. Never from anything else.
    @ObservationIgnored private(set) var here: Coordinate?
    @ObservationIgnored private var hasAskedWhere = false
    @ObservationIgnored private var patience: Task<Void, Never>?
    /// The middle of what the map shows.
    @ObservationIgnored private(set) var centre: Coordinate?

    /// The user's own places, for the search to open with.
    @ObservationIgnored private(set) var known: [DaijinCore.MapPin] = []
    @ObservationIgnored private var pins: [Place.ID: Pin] = [:]
    /// Places that shut before the user ever went.
    @ObservationIgnored private var closed: [DaijinCore.MapPin] = []
    /// Where only friends have been, whether or not it shows.
    @ObservationIgnored private var friendPins: [Pin] = []
    /// What Apple knows around the places the map stood over, in memory only.
    @ObservationIgnored private var around: [Pin] = []
    /// Where Apple was asked, and how wide.
    @ObservationIgnored private var asked: [(centre: Coordinate, width: Double)] = []
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// The best known starter places of each city.
    @ObservationIgnored private var notable: Set<Place.ID> = []
    /// The pick and the notes the pins were last put together with.
    @ObservationIgnored private var stuck: Stuck?
    /// Counts the reads of friends' places, so an older answer never lands on a newer one.
    @ObservationIgnored private var friendRead = 0
    @ObservationIgnored private var naming: Task<Void, Never>?
    /// The map stands on its first city.
    @ObservationIgnored private(set) var hasOpened = false
    @ObservationIgnored private var landed = 0
    @ObservationIgnored private var hasLastVisit = false
    /// Where that was. The cat sits there.
    @ObservationIgnored private var lastPlace: Place?
    @ObservationIgnored private(set) weak var app: AppModel?

    init(app: AppModel) {
        self.app = app
        showsFriends = app.showsFriendsOnMap
        canvas = MapCanvas(moments: app.moments)
        canvas.onSelect = { [weak self] pin in self?.picked(pin) }
        canvas.onSettle = { [weak self] centre, width in self?.settled(at: centre, width: width) }
        canvas.onFollow = { [weak self] in self?.isOnUser = $0 }
        canvas.onSeek = { [weak self] in self?.seeks($0) }
        canvas.onLocate = { [weak self, weak app] in
            app?.locator.found(Coordinate($0))
            if let self, hasAskedWhere { here = Coordinate($0) }
        }
        canvas.onCatLanded = { [weak self] in self?.catLandings += 1 }
        nameMap()
    }

    // MARK: - Loading

    /// Reads the journal for the pins and the week.
    func load() async {
        guard let app, let journal = app.journal else { return }
        do {
            // The sample lives in its own time, so "this week" is the ledger's.
            let now = app.clock
            let mine = try await journal.mapPins(), shut = try await journal.closedPins()
            let last = try await journal.lastVisit(asOf: now)
            let been = try await app.travels().towns.map(\.town).filter { $0.city == nil }
            let summary = try await journal.weekSummary(containing: now, calendar: app.calendar)
            // Together with the user's own, so a place both have been to never stands there twice.
            let friends = await readFriends(beyond: mine)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            known = mine
            closed = shut
            // One that was picked stays in the menu before anybody has been there.
            towns = been + [app.chosenTown].compactMap(\.self).filter { !been.contains($0) }
            if let friends { friendPins = friends }
            // A visit added just now lands, once.
            var landing: Place.ID?
            if let arrival = app.arrival, arrival.count != landed {
                landed = arrival.count
                landing = arrival.place
            }
            compose(landing: landing)
            hasLastVisit = last != nil
            awaitsFirstVisit = last == nil
            let isFirst = !hasOpened
            if isFirst {
                hasOpened = true
                open(on: last?.place)
            }
            lastPlace = last?.place
            canvas.sitCat(on: last?.place.id, at: last?.place.coordinate.location ?? town?.centre.location ?? city.heart)
            week = summary.placeCount > 0 ? Week(places: summary.placeCount, new: summary.newPlaceCount) : nil
            // Friends may have come while the journal was read, or their read was overtaken.
            if friends == nil || isFirst { await loadFriends() } else { nameFriendPins() }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "The map couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// Puts the pins together: the user's own, then friends' where the user has
    /// none, then the starter places nobody known has been to, and Apple's.
    private func compose(landing: Place.ID? = nil) {
        guard let app else { return }
        let now = app.now
        if notable.isEmpty { notable = Self.bestKnown(in: app.catalogue) }
        var all = (known + closed).map(Pin.init), taken = Set(all.map(\.id))
        if showsFriends {
            let friends = friendPins.filter { !taken.contains($0.id) }
            all += friends
            taken.formUnion(friends.map(\.id))
        }
        all += app.catalogue.places.lazy.filter { !taken.contains($0.placeID) }
            .map { Pin($0.place(now: now), kind: .starter, fame: $0.score, isNotable: self.notable.contains($0.placeID)) }
        all += around.filter { !taken.contains($0.id) }
        stick(to: &all)
        pins = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        filters = MapFilter.allCases.filter { filter in all.contains { filter.matches($0) } }
        if let filter, !filters.contains(filter) { self.filter = nil }
        canvas.show(filter.map { filter in all.filter { filter.matches($0) }.map(Self.standingOut) } ?? all, landing: landing)
        if let place, let fresh = pins[place.id] { self.place = Self.shown(in: fresh) }
    }

    /// What Apple says a place is belongs on its pin only. Its sheet asks again,
    /// and nothing that goes on from there carries it.
    private static func shown(in pin: Pin) -> Place {
        var place = pin.place
        if pin.kind == .starter || pin.kind == .found, place.origin == .apple { place.category = .other }
        return place
    }

    /// Asked for by its kind, every one of them shows its symbol.
    private static func standingOut(_ pin: Pin) -> Pin {
        var pin = pin
        pin.isNotable = true
        return pin
    }

    /// Thirty of each city, without the branches of a chain.
    private static func bestKnown(in catalogue: SeedCatalogue) -> Set<Place.ID> {
        let cities = Dictionary(grouping: catalogue.places.filter { !$0.isChain }, by: \.city)
        return Set(cities.values.flatMap { $0.sorted { ($1.score, $0.id) < ($0.score, $1.id) }.prefix(30).map(\.placeID) })
    }

    // MARK: - What waits somewhere

    private struct Stuck: Equatable {
        var pick: Place.ID?
        var notes: [LeftNote.ID]
    }

    private var toStick: Stuck {
        Stuck(pick: app?.round.today?.place.id, notes: app?.social.notes.sealed.map(\.id) ?? [])
    }

    /// Marks where a note waits and where the cat wants to go today. A place
    /// the map wouldn't show otherwise gets a pin for it.
    private func stick(to all: inout [Pin]) {
        guard let app else { return }
        stuck = toStick
        if let pick = app.round.today?.place {
            if let index = all.firstIndex(where: { $0.id == pick.id }) {
                // Been there by now, it is no pick any more.
                if !all[index].isVisited { all[index].sticker = .pick }
            } else {
                var pin = Pin(pick, kind: .starter)
                pin.sticker = .pick
                all.append(pin)
            }
        }
        for note in app.social.notes.sealed {
            if let index = all.firstIndex(where: { note.spot.isSame(as: $0.place) }) {
                all[index].sticker = .note
            } else if let place = app.social.keepable(SharedSpot(note.spot)) {
                var pin = Pin(place, kind: .starter)
                pin.sticker = .note
                all.append(pin)
            }
        }
    }

    /// The round was read again, or a note came or opened.
    func stickAgain() {
        if hasOpened, stuck != toStick { compose() }
    }

    // MARK: - One kind only

    /// Shows this kind and nothing else, or everything again.
    func toggle(_ wanted: MapFilter) {
        filter = filter == wanted ? nil : wanted
        selections += 1
        compose()
        guard filter != nil else { return }
        canvas.bring(pins.values.filter { wanted.matches($0) }.map(\.place.coordinate.location))
    }

    // MARK: - Apple's places

    /// Where Daijin has no list of its own the map shows Apple's places to eat,
    /// and in the two cities from a few streets away. They are only shown:
    /// one enters the journal when the user keeps it, and not before.
    private func lookAround(_ spot: Coordinate, width: Double) {
        asking?.cancel()
        guard let app, !app.isDemo, hasOpened, width > 0, width < (City.containing(spot) == nil ? 10_000 : 2_000),
              !asked.contains(where: { $0.centre.distance(to: spot) < width / 3 && $0.width < width * 2.5 && $0.width > width / 1.5 }) else { return }
        asking = Task { [weak self] in
            // The map may only be passing.
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let region = self?.canvas.view.region, let found = await app.capture.nearby.places(in: region) else { return }
            guard !Task.isCancelled, let self else { return }
            // A long way round the country isn't kept.
            if around.count > 500 {
                around = []
                asked = []
            }
            asked.append((centre: spot, width: width))
            let known = Set(around.map(\.id))
            let listed = (self.known + closed).map(\.place) + friendPins.map(\.place)
            let fresh = found.filter { !known.contains($0.id) && !isListed($0, among: listed) }
            guard !fresh.isEmpty else { return }
            around += fresh.enumerated().map { Pin($1, kind: .starter, fame: max(0, 40 - Double($0)), isNotable: $0 < 15) }
            compose()
        }
    }

    /// The same door under Apple's name and under one the map has already.
    private func isListed(_ place: Place, among places: [Place]) -> Bool {
        let seeds = app?.catalogue.nearest(to: place.coordinate, within: 120) ?? []
        let near = seeds.map(\.candidate) + places.filter { $0.coordinate.distance(to: place.coordinate) < 120 }.map { PlaceCandidate($0) }
        return near.contains { PlaceMatcher.nameLikeness(place.name, to: $0) >= 0.85 }
    }

    /// Everything the map can show near its middle, the nearest first, for a
    /// search that nobody typed anything into yet.
    var nearbyPins: [Pin] {
        guard let centre = centre ?? app?.locator.lastKnown else { return [] }
        return around.filter { $0.place.coordinate.distance(to: centre) < 15_000 }
            .sorted { $0.place.coordinate.distance(to: centre) < $1.place.coordinate.distance(to: centre) }
    }

    // MARK: - Friends

    /// Friends' places that have a name, for the search.
    var friendPlaces: [Place] { friendPins.filter(\.isNamed).map(\.place) }

    /// There is somebody whose places could be on the map.
    var offersFriends: Bool { app.map { $0.social.phase == .ready && !$0.social.friends.isEmpty } ?? false }

    func showFriends(_ isOn: Bool) {
        showsFriends = isOn
        app?.showsFriendsOnMap = isOn
        // The pin whose sheet is open stays until that closes.
        compose()
    }

    /// Something about friends changed. The user's own pins are as they were read.
    func loadFriends() async {
        guard hasOpened, let friends = await readFriends(beyond: known), !Task.isCancelled else { return }
        if friends != friendPins || stuck != toStick {
            friendPins = friends
            compose()
        }
        nameFriendPins()
        #if DEBUG
        showAskedFriend()
        #endif
    }

    /// Compared and grouped off the main thread, by the store. `nil` when a newer read is under way.
    private func readFriends(beyond mine: [DaijinCore.MapPin]) async -> [Pin]? {
        guard let app, let journal = app.journal else { return nil }
        friendRead += 1
        let read = friendRead
        let places = (try? await journal.places()) ?? []
        let spots = await app.social.friendSpots(beyond: mine.map(\.place), known: places)
        guard read == friendRead else { return nil }
        return spots.compactMap(pin(for:))
    }

    /// The journal's row for the place, the catalogue's, or a new one that
    /// stands for it until the user keeps it.
    private func pin(for spot: FriendSpot) -> Pin? {
        guard let app else { return nil }
        let shared = SharedSpot(spot.place)
        if let known = spot.known { return Pin(known, spot: spot, isNamed: true) }
        if shared.reference.provider == .seed, let seed = shared.reference.providerPlaceID.flatMap({ app.catalogue.place(id: $0) }) {
            return Pin(seed.place(now: app.now), spot: spot, isNamed: true)
        }
        let answer = shared.appleID.flatMap { app.social.appleAnswers[$0] }
        guard let coordinate = answer?.coordinate ?? shared.coordinate else { return nil }
        let name = answer?.name ?? shared.name
        let place = shared.place(
            named: name ?? City.containing(coordinate).map { "A place in \($0.name)" } ?? "A place", at: coordinate, category: shared.reference.placeCategory
        )
        return Pin(place, spot: spot, isNamed: name != nil)
    }

    /// Apple names its places only when asked, one at a time. The newest few
    /// are asked for ahead; any other when it is picked.
    private func nameFriendPins() {
        guard showsFriends, naming == nil else { return }
        let unnamed = friendPins.lazy.filter { !$0.isNamed }.prefix(20).compactMap(\.place.appleID)
        guard !unnamed.isEmpty else { return }
        naming = Task { [weak self] in
            for id in unnamed { await self?.app?.social.lookUp(id) }
            guard let self else { return }
            naming = nil
            if unnamed.contains(where: { self.app?.social.appleAnswers[$0]?.name != nil }) { await loadFriends() }
        }
    }

    /// The name of the place whose sheet is open, if nobody has asked Apple yet.
    /// `false` when it still isn't known.
    func nameChosen() async -> Bool {
        guard let id = place?.id, let pin = pins[id], !pin.isNamed else { return true }
        await app?.social.lookUp(pin.place.appleID)
        await loadFriends()
        return pins[id]?.isNamed ?? true
    }

    #if DEBUG
    /// `-mapFriend 1` opens the newest of friends' places, or the one with that name.
    private func showAskedFriend() {
        guard let asked = MapDebug.friend, !MapDebug.isFriendSpent, !friendPins.isEmpty else { return }
        MapDebug.isFriendSpent = true
        show(friendPins.first { $0.place.name.localizedCaseInsensitiveCompare(asked) == .orderedSame } ?? friendPins[0])
    }
    #endif

    /// Opens on the city of the last visit, else the one the user is in, else
    /// the one picked last, else Chennai. Somebody who is far from their last
    /// visit by now sees where they are. A town that was picked goes before the
    /// city it is near. Set once, without a flight.
    private func open(on last: Place?) {
        guard let app else { return }
        var centre: CLLocationCoordinate2D?
        let here = app.locator.access == .allowed ? app.locator.lastKnown : nil
        if !app.isDemo, let last, let here, here.distance(to: last.coordinate) > 35_000 {
            if let near = City.containing(here) { city = near } else { town = app.atlas.town(at: here) }
            centre = here.location
        } else if let last, let lastCity = last.city ?? City.containing(last.coordinate) {
            city = lastCity
            // Somewhere out of the opening view: open on the place instead.
            if last.coordinate.distance(to: Coordinate(lastCity.heart)) > 3_200 { centre = last.coordinate.location }
        } else if let last, let away = app.atlas.town(at: last.coordinate) {
            // Away from both cities: the map opens where the user is, and not at home.
            town = away
            centre = last.coordinate.location
        } else if last == nil, let chosen = app.chosenTown {
            town = chosen
            centre = chosen.centre.location
        } else if let here, City.containing(here) == nil, let near = app.atlas.town(at: here) {
            town = near
            centre = here.location
        } else if let here, let near = City.nearest(to: here) {
            city = near
        } else if let chosen = app.chosenCity {
            city = chosen
        }
        #if DEBUG
        // To look at a screen without tapping there: `-mapCity`, `-mapSpan` (metres across).
        // From the launch only: the city picked last is kept under the same name.
        if let name = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mapCity"] as? String {
            if let asked = City(rawValue: name) {
                city = asked
                town = nil
                centre = nil
            } else if let asked = app.atlas.towns(in: "IN", matching: name).first {
                town = asked
                centre = asked.centre.location
            }
        }
        let span = UserDefaults.standard.double(forKey: "mapSpan")
        if span > 0, span < 3_000, let last, last.city == city { centre = last.coordinate.location }
        if span > 0 { return canvas.look(at: centre ?? city.heart, width: span, animated: false) }
        #endif
        canvas.look(at: centre ?? city.heart, width: town == nil ? City.openingWidth : Self.townWidth, animated: false)
    }

    /// Metres across a town without a list, close enough for Apple's places to show their symbols.
    private static let townWidth: CLLocationDistance = 4_000

    private func nameMap() { canvas.view.accessibilityLabel = "Map of \(name)" }

    // MARK: - City

    func choose(_ area: Area) {
        switch area {
        case .city(let city): choose(city)
        case .town(let town): choose(town)
        }
    }

    /// Flies to the user's own places in a town, and to its middle where they have none.
    func choose(_ town: Town) {
        if let city = town.city { return choose(city) }
        close()
        self.town = town
        let spots = known.filter { isHere($0.place) }.map { MKMapPoint($0.place.coordinate.location) }
        guard let first = spots.first else {
            // Where they have never been, the cat goes ahead and waits.
            canvas.sitCat(on: nil, at: town.centre.location)
            return canvas.look(at: town.centre.location, width: Self.townWidth)
        }
        seatCat()
        let all = spots.reduce(MKMapRect(origin: first, size: MKMapSize())) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        // The screen is about half as wide as it is high.
        let width = max(all.width, all.height / 2) * 1.5 / MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        canvas.look(at: MKMapPoint(x: all.midX, y: all.midY).coordinate, width: max(width, Self.townWidth))
    }

    /// The town was looked for by its name. Before the first visit that says
    /// where the user lives; a look around with the menu never does.
    func live(in town: Town) {
        if !hasLastVisit, app?.isDemo == false {
            app?.choose(town)
            if town.city == nil, !towns.contains(town) { towns.append(town) }
        }
        choose(town)
    }

    /// The cat goes back to the place of the last visit, and without one along to the town.
    private func seatCat() {
        if let lastPlace {
            canvas.sitCat(on: lastPlace.id, at: lastPlace.coordinate.location)
        } else {
            canvas.sitCat(on: nil, at: town?.centre.location ?? city.heart)
        }
    }

    /// Whether a place is where the map is.
    func isHere(_ place: Place) -> Bool {
        guard let town else { return place.city == city }
        // A part of a larger town has no visits of its own.
        return app.map { $0.atlas.town(at: place.coordinate)?.id == $0.atlas.around(town).id } ?? false
    }

    func choose(_ city: City) {
        self.city = city
        town = nil
        close()
        canvas.look(at: city.heart, width: City.openingWidth)
        seatCat()
    }

    /// The label follows the map wherever it is carried. Over open country it stays.
    private func settled(at centre: CLLocationCoordinate2D, width: CLLocationDistance) {
        let spot = Coordinate(centre)
        self.centre = spot
        if let here = City.containing(spot) {
            if here != city { city = here }
            if town != nil { town = nil }
        } else if let town, town.centre.distance(to: spot) <= max(town.reach, 8_000) {
            // Still there, also over the edge of it.
        } else if let here = towns.first(where: { $0.centre.distance(to: spot) <= $0.reach }) {
            town = here
        } else if width < 60_000, let here = app?.atlas.town(at: spot), here != town {
            town = here
        }
        lookAround(spot, width: width)
    }

    // MARK: - Selection

    private func picked(_ pin: Pin?) {
        if let pin {
            // The map also says so when the pin the cat picked comes into view.
            if catPick?.place != pin.id { dropPick() }
            place = Self.shown(in: pin)
            placeIsVisited = pin.isVisited
            placeIsFriends = pin.kind == .friend
            open(.place)
            selections += 1
            if !pin.isNamed { Task { _ = await nameChosen() } }
        } else {
            if next == .place { next = nil }
            if sheet == .place || sheet == .round { sheet = nil }
        }
    }

    /// Opens a place's sheet and flies to it: from search, or from another tab.
    func show(_ place: Place) {
        show(pins[place.id] ?? Pin(place, kind: .found))
    }

    private func show(_ pin: Pin) {
        dropPick()
        if let filter, !filter.matches(pin) {
            self.filter = nil
            compose()
        }
        self.place = Self.shown(in: pin)
        placeIsVisited = pin.isVisited
        placeIsFriends = pin.kind == .friend
        open(.place)
        if !pin.isNamed { Task { _ = await nameChosen() } }
        canvas.choose(pin, flying: true)
    }

    /// The same for a place known only by its identifier. One the map has no
    /// pin for yet, or none any more, is read from the journal.
    func show(_ id: Place.ID) async {
        if let pin = pins[id] { return show(pin) }
        guard let journal = app?.journal else { return }
        if let own = try? await journal.mapPins().first(where: { $0.id == id }) { return show(Pin(own)) }
        if let place = try? await journal.place(id) { return show(Pin(place, kind: .found)) }
        // A starter place of the other city, or one the map doesn't draw.
        if let seed = app?.catalogue.places.first(where: { $0.placeID == id }) { show(Pin(seed.place(now: .now), kind: .found)) }
    }

    /// For a debug launch: a place by its name.
    func show(named name: String) {
        if let pin = pins.values.first(where: { $0.place.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { show(pin.place) }
    }

    func close() {
        next = nil
        sheet = nil
    }

    /// Opens a sheet, after the one before it has gone.
    func open(_ wanted: Sheet) {
        if wanted != .place { dropPick() }
        guard sheet != wanted else { return }
        guard isCovered else { return sheet = wanted }
        next = wanted
        sheet = nil
    }

    /// The last sheet is off the screen.
    func sheetGone() {
        leaving?.cancel()
        guard sheet == nil else { return }
        isCovered = false
        guard let wanted = next else { return }
        next = nil
        sheet = wanted
    }

    /// A sheet taken back before it came up never says that it went.
    private func expectGone() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.sheetGone() }
        }
    }

    /// The sheet went, by a tap or a swipe: the pin lets go.
    func sheetChanged() {
        if sheet != .round, next != .round, let app, !app.round.running.isEmpty { Task { await app.round.end() } }
        guard sheet != .place, sheet != .round, next != .place, next != .round else { return }
        catPick = nil
        canvas.choose(nil)
        canvas.cover(0)
    }

    // MARK: - Today's round

    func beginRound() {
        guard let app, !app.round.stops.isEmpty else { return }
        app.round.begin()
        open(.round)
        flyToStop()
    }

    func nextStop() {
        guard let app else { return }
        if app.round.next() { flyToStop() } else { close() }
    }

    /// The map goes to the stop. One without a known spot leaves it where it is.
    private func flyToStop() {
        guard let app, let stop = app.round.current else { return }
        let place: Place? = switch stop {
        case .visit(let item): app.social.keepable(SharedSpot(item))
        case .memory(_, let place, _): place
        case .pick(let pick): pick.place
        }
        guard let place else { return canvas.choose(nil) }
        canvas.choose(pins[place.id] ?? Pin(place, kind: .found), flying: true)
    }

    /// The user asks the cat for another place today.
    func anotherToday() async {
        guard let app, await app.round.another() else { return }
        stickAgain()
        if sheet == .round { flyToStop() }
    }

    // MARK: - Where the user is

    func locate() {
        guard let app else { return }
        hasAskedWhere = true
        if app.locator.isPretending, let here = app.locator.lastKnown {
            self.here = here
            canvas.look(at: here.location, width: 1_800)
        } else {
            if let known = canvas.view.userLocation.location { here = Coordinate(known.coordinate) }
            canvas.lookAtUser()
        }
    }

    /// Eight seconds, and then the map stays where it is and says so.
    private func seeks(_ isSeeking: Bool) {
        self.isSeeking = isSeeking
        patience?.cancel()
        guard isSeeking else { return }
        patience = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.canvas.stopSeeking()
            self?.app?.problem = "Couldn’t find you. Try again outside."
        }
    }
}
