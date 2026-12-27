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

        var id: Self { self }
    }

    /// "This week · 5 places · ₹3,240". The count is the journal's, the money the ledger's.
    struct Week: Equatable {
        var places: Int
        var spent: SpendingTotal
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
    private(set) var week: Week?
    /// Nobody has taken a photo with this journal yet, so the map says how it starts.
    private(set) var awaitsFirstVisit = false
    /// Still centred on the user since locate was tapped.
    private(set) var isOnUser = false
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

    /// The user's own places, for the search to open with.
    @ObservationIgnored private(set) var known: [DaijinCore.MapPin] = []
    @ObservationIgnored private var pins: [Place.ID: Pin] = [:]
    /// Places that shut before the user ever went.
    @ObservationIgnored private var closed: [DaijinCore.MapPin] = []
    /// Where only friends have been, whether or not it shows.
    @ObservationIgnored private var friendPins: [Pin] = []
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
        canvas.onSettle = { [weak self] centre in self?.settled(at: centre) }
        canvas.onFollow = { [weak self] in self?.isOnUser = $0 }
        canvas.onLocate = { [weak self, weak app] in
            app?.locator.found(Coordinate($0))
            if let self, hasAskedWhere { here = Coordinate($0) }
        }
        canvas.onCatLanded = { [weak self] in self?.catLandings += 1 }
        nameMap()
    }

    // MARK: - Loading

    /// Reads the journal for the pins and the week, and the ledger for what
    /// the week cost. Two files, two questions.
    func load() async {
        guard let app, let journal = app.journal, let ledger = app.store else { return }
        do {
            // The sample lives in its own time, so "this week" is the ledger's.
            let now = app.now
            let mine = try await journal.mapPins(), shut = try await journal.closedPins()
            let last = try await journal.lastVisit(asOf: now)
            let been = try await app.travels().towns.map(\.town).filter { $0.city == nil }
            let summary = try await journal.weekSummary(containing: now, calendar: app.calendar)
            let spent = try await ledger.visitSpending(for: summary.visitIDs)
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
            week = summary.placeCount > 0 ? Week(places: summary.placeCount, spent: spent) : nil
            // Friends may have come while the journal was read, or their read was overtaken.
            if friends == nil || isFirst { await loadFriends() } else { nameFriendPins() }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "The map couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// Puts the pins together: the user's own, then friends' where the user has
    /// none, then the starter places nobody known has been to.
    private func compose(landing: Place.ID? = nil) {
        guard let app else { return }
        let now = app.now
        var all = (known + closed).map(Pin.init), taken = Set(all.map(\.id))
        if showsFriends {
            let friends = friendPins.filter { !taken.contains($0.id) }
            all += friends
            taken.formUnion(friends.map(\.id))
        }
        all += app.catalogue.places.lazy.filter { !taken.contains($0.placeID) }.map { Pin($0.place(now: now), kind: .starter, fame: $0.score) }
        pins = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        canvas.show(all, landing: landing)
        if let place, let fresh = pins[place.id] { self.place = fresh.place }
    }

    // MARK: - Friends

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
        if friends != friendPins {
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

    /// Opens on the city of the last visit, else the one nearest to the user,
    /// else the one picked last, else Chennai. A town that was picked goes before
    /// the city it is near. Set once, without a flight.
    private func open(on last: Place?) {
        guard let app else { return }
        var centre: CLLocationCoordinate2D?
        if let last, let lastCity = last.city ?? City.containing(last.coordinate) {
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
        } else if app.locator.access == .allowed, let here = app.locator.lastKnown, let near = City.nearest(to: here) {
            city = near
        } else if let chosen = app.chosenCity {
            city = chosen
        }
        var width = City.openingWidth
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
        if span > 0 { width = span }
        if span > 0, span < 3_000, let last, last.city == city { centre = last.coordinate.location }
        #endif
        canvas.look(at: centre ?? city.heart, width: width, animated: false)
    }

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
        if !hasLastVisit {
            // A look at where they were on a trip says nothing about where they live.
            if app?.isDemo == false { app?.choose(town) }
            canvas.sitCat(on: nil, at: town.centre.location)
        }
        let spots = known.map(\.place.coordinate).filter { app?.atlas.town(at: $0)?.id == town.id }.map { MKMapPoint($0.location) }
        guard let first = spots.first else {
            // Where they have never been, the cat goes ahead and waits.
            canvas.sitCat(on: nil, at: town.centre.location)
            return canvas.look(at: town.centre.location, width: City.openingWidth)
        }
        seatCat()
        let all = spots.reduce(MKMapRect(origin: first, size: MKMapSize())) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        // The screen is about half as wide as it is high.
        let width = max(all.width, all.height / 2) * 1.5 / MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        canvas.look(at: MKMapPoint(x: all.midX, y: all.midY).coordinate, width: max(width, City.openingWidth))
    }

    /// The cat goes back to the place of the last visit.
    private func seatCat() {
        if let lastPlace { canvas.sitCat(on: lastPlace.id, at: lastPlace.coordinate.location) }
    }

    /// Whether a place is where the map is.
    func isHere(_ place: Place) -> Bool {
        if let town { app?.atlas.town(at: place.coordinate)?.id == town.id } else { place.city == city }
    }

    func choose(_ city: City) {
        self.city = city
        town = nil
        // Nor does a look at a city, for somebody from another town.
        if !hasLastVisit || app?.chosenTown == nil { app?.chosenCity = city }
        close()
        canvas.look(at: city.heart, width: City.openingWidth)
        if hasLastVisit { seatCat() } else { canvas.sitCat(on: nil, at: city.heart) }
    }

    /// The label follows the map when it is carried to the other city, or to a town the user knows.
    private func settled(at centre: CLLocationCoordinate2D) {
        let spot = Coordinate(centre)
        if let here = City.containing(spot) {
            if here != city { city = here }
            if town != nil { town = nil }
        } else if let here = towns.first(where: { $0.centre.distance(to: spot) <= $0.reach }), here != town {
            town = here
        }
    }

    // MARK: - Selection

    private func picked(_ pin: Pin?) {
        if let pin {
            // The map also says so when the pin the cat picked comes into view.
            if catPick?.place != pin.id { dropPick() }
            place = pin.place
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
        self.place = pin.place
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
        case .memory(_, let place, _), .pick(let place): place
        }
        guard let place else { return canvas.choose(nil) }
        canvas.choose(pins[place.id] ?? Pin(place, kind: .found), flying: true)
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
}
