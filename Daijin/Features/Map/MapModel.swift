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

    private(set) var city = City.chennai {
        didSet { canvas.view.accessibilityLabel = "Map of \(city.name)" }
    }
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
    private(set) var week: Week?
    /// Still centred on the user since locate was tapped.
    private(set) var isOnUser = false
    /// Count up for the hand to feel: a pin picked, the cat landing.
    private(set) var selections = 0
    private(set) var catLandings = 0

    @ObservationIgnored let canvas: MapCanvas
    /// The user's own places, for the search to open with.
    @ObservationIgnored private(set) var known: [DaijinCore.MapPin] = []
    @ObservationIgnored private var pins: [Place.ID: Pin] = [:]
    /// The map stands on its first city.
    @ObservationIgnored private(set) var hasOpened = false
    @ObservationIgnored private var landed = 0
    @ObservationIgnored private var hasLastVisit = false
    @ObservationIgnored private weak var app: AppModel?

    init(app: AppModel) {
        self.app = app
        canvas = MapCanvas(moments: app.moments)
        canvas.onSelect = { [weak self] pin in self?.picked(pin) }
        canvas.onSettle = { [weak self] centre in self?.settled(at: centre) }
        canvas.onFollow = { [weak self] in self?.isOnUser = $0 }
        canvas.onLocate = { [weak app] in app?.locator.found(Coordinate($0)) }
        canvas.onCatLanded = { [weak self] in self?.catLandings += 1 }
        canvas.view.accessibilityLabel = "Map of \(city.name)"
    }

    // MARK: - Loading

    /// Reads the journal for the pins and the week, and the ledger for what
    /// the week cost. Two files, two questions.
    func load() async {
        guard let app, let journal = app.journal, let ledger = app.store else { return }
        do {
            // The sample lives in its own time, so "this week" is the ledger's.
            let now = app.now
            let mine = try await journal.mapPins()
            let own = mine.map(Pin.init)
            let last = try await journal.lastVisit(asOf: now)
            let summary = try await journal.weekSummary(containing: now, calendar: app.calendar)
            let spent = try await ledger.visitSpending(for: summary.visitIDs)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }

            let ownIDs = Set(own.map(\.id))
            let starters = app.catalogue.places.lazy.filter { !ownIDs.contains($0.placeID) }.map { Pin($0.place(now: now), kind: .starter, fame: $0.score) }
            let all = own + starters
            pins = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            // A visit added just now lands, once.
            var landing: Place.ID?
            if let arrival = app.arrival, arrival.count != landed {
                landed = arrival.count
                landing = arrival.place
            }
            canvas.show(all, landing: landing)
            known = mine
            hasLastVisit = last != nil
            if !hasOpened {
                hasOpened = true
                open(on: last?.place)
            }
            canvas.sitCat(on: last?.place.id, at: last?.place.coordinate.location ?? city.heart)
            week = summary.placeCount > 0 ? Week(places: summary.placeCount, spent: spent) : nil
            if let place, let fresh = pins[place.id] { self.place = fresh.place }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "The map couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// Opens on the city of the last visit, else the one nearest to the user,
    /// else the one picked last, else Chennai. Set once, without a flight.
    private func open(on last: Place?) {
        guard let app else { return }
        var centre: CLLocationCoordinate2D?
        if let last, let lastCity = last.city ?? City.containing(last.coordinate) {
            city = lastCity
            // Somewhere out of the opening view: open on the place instead.
            if last.coordinate.distance(to: Coordinate(lastCity.heart)) > 3_200 { centre = last.coordinate.location }
        } else if app.locator.access == .allowed, let here = app.locator.lastKnown, let near = City.nearest(to: here) {
            city = near
        } else if let chosen = app.chosenCity {
            city = chosen
        }
        var width = City.openingWidth
        #if DEBUG
        // To look at a screen without tapping there: `-mapCity`, `-mapSpan` (metres across).
        if let name = UserDefaults.standard.string(forKey: "mapCity"), let asked = City(rawValue: name) {
            city = asked
            centre = nil
        }
        let span = UserDefaults.standard.double(forKey: "mapSpan")
        if span > 0 { width = span }
        if span > 0, span < 3_000, let last, last.city == city { centre = last.coordinate.location }
        #endif
        canvas.look(at: centre ?? city.heart, width: width, animated: false)
    }

    // MARK: - City

    func choose(_ city: City) {
        self.city = city
        app?.chosenCity = city
        close()
        canvas.look(at: city.heart, width: City.openingWidth)
        if !hasLastVisit { canvas.sitCat(on: nil, at: city.heart) }
    }

    /// The label follows the map when it is carried to the other city.
    private func settled(at centre: CLLocationCoordinate2D) {
        if let here = City.containing(Coordinate(centre)), here != city { city = here }
    }

    // MARK: - Selection

    private func picked(_ pin: Pin?) {
        if let pin {
            place = pin.place
            placeIsVisited = pin.kind == .visited
            open(.place)
            selections += 1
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
        self.place = pin.place
        placeIsVisited = pin.kind == .visited
        open(.place)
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
        if app.locator.isPretending, let here = app.locator.lastKnown {
            canvas.look(at: here.location, width: 1_800)
        } else {
            canvas.lookAtUser()
        }
    }
}
