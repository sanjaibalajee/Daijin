import AppIntents
import CoreSpotlight
import DaijinCore
import Foundation
import Observation

/// Keeps Spotlight and Siri in step with the user's own journal, and opens what
/// was asked for there.
///
/// It hands over `Findable` cards and nothing else: no amount, no friend, nobody
/// who was there, no "Only me" visit, and never the sample. Only what changed
/// goes over, away from the main thread, one round after another.
@Observable
final class SpotlightShelf {
    /// The user lets Spotlight and Siri know. On until they say otherwise.
    private(set) var isOn: Bool

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let defaults: UserDefaults
    /// Never for a test's ledger.
    @ObservationIgnored private let isKept: Bool
    /// The change that waits for others to follow it.
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// The last round of work. The next one starts when it is over.
    @ObservationIgnored private var working: Task<Void, Never>?
    /// Asked for, and not opened yet.
    @ObservationIgnored private var errand: Errand?

    private static let key = "findsInSpotlight"

    enum Errand {
        case place(Place.ID), visit(Visit.ID), dish(String), pick
    }

    init(defaults: UserDefaults, isKept: Bool) {
        self.defaults = defaults
        self.isKept = isKept
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func attach(to app: AppModel) { self.app = app }

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        let kept = defaults.object(forKey: Self.key) as? Bool ?? true
        if kept != isOn { isOn = kept }
    }

    // MARK: - Keeping up

    private var mayWrite: Bool { isKept && isOn && app?.isErasing == false }

    /// The journal may have changed. Several changes in a row are one round.
    func changed() {
        guard mayWrite else { return }
        waiting?.cancel()
        waiting = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            waiting = nil
            await inTurn { await self.update() }
        }
    }

    /// The app is about to be suspended: a visit that was just deleted or set
    /// to "Only me" is off the shelf before that.
    func finish() async {
        if let waiting {
            waiting.cancel()
            self.waiting = nil
            await inTurn { await self.update() }
        } else {
            await working?.value
        }
    }

    /// The switch on the Privacy page. Off, everything is taken back at once.
    func setOn(_ on: Bool) {
        isOn = on
        defaults.set(on, forKey: Self.key)
        if on { return changed() }
        Task {
            if await forget() { return }
            // Still there, so the switch says so.
            isOn = true
            defaults.set(true, forKey: Self.key)
            app?.problem = "Spotlight couldn’t be cleared. Try again."
        }
    }

    /// Takes everything back. Returns whether it is gone.
    @discardableResult
    func forget() async -> Bool {
        guard isKept else { return true }
        waiting?.cancel()
        waiting = nil
        errand = nil
        var isGone = false
        await inTurn { isGone = await Self.clear() }
        DaijinShortcuts.updateAppShortcutParameters()
        return isGone
    }

    /// One round at a time, so taking back never overtakes handing over.
    private func inTurn(_ work: @escaping () async -> Void) async {
        let before = working
        let task = Task {
            await before?.value
            await work()
        }
        working = task
        await task.value
    }

    private func update() async {
        guard mayWrite, let app, let journal = try? await app.openJournal().personal else { return }
        await app.loadCatalogue()
        guard let cards = try? await journal.findable(catalogue: app.catalogue), mayWrite else { return }
        let moments = app.moments
        let thumbs = Dictionary(
            (cards.places.compactMap(\.thumbName) + cards.visits.compactMap(\.thumbName)).compactMap { name in moments.url(named: name).map { (name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        // Whatever fails is tried again with the next change.
        guard await Self.handOver(cards, thumbs: thumbs) == true else { return }
        DaijinShortcuts.updateAppShortcutParameters()
    }

    // MARK: - The index

    /// Beside other things that can be made again: a restored iPhone starts
    /// with an empty index, and so must this.
    private nonisolated static var file: URL { .cachesDirectory.appending(path: "Spotlight.json", directoryHint: .notDirectory) }

    /// A round of cards at a time, so a large journal never sits in memory twice.
    private nonisolated static let batch = 200

    /// Returns whether anything changed, or `nil` when it couldn't be done.
    @concurrent
    private nonisolated static func handOver(_ cards: Findable.Cards, thumbs: [String: URL]) async -> Bool? {
        do {
            let index = CSSearchableIndex.default()
            var before = Findable.Fingerprints()
            if let known = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Findable.Fingerprints.self, from: $0) }) {
                before = known
            } else {
                // Nobody knows what is there, so it starts over.
                guard await clear() else { return nil }
            }
            let changes = try Findable.changes(to: cards, since: before)
            guard !changes.isEmpty else { return false }
            try write(changes.during)
            if !changes.goneVisits.isEmpty { try await index.deleteAppEntities(identifiedBy: changes.goneVisits.map(\.rawValue), ofType: VisitEntity.self) }
            if !changes.gonePlaces.isEmpty { try await index.deleteAppEntities(identifiedBy: changes.gonePlaces.map(\.rawValue), ofType: PlaceEntity.self) }
            for start in stride(from: 0, to: changes.places.count, by: batch) {
                let part = changes.places[start..<min(start + batch, changes.places.count)]
                // A place comes before one visit to it.
                try await index.indexAppEntities(part.map { PlaceEntity($0, thumb: $0.thumbName.flatMap { thumbs[$0] }) }, priority: 1)
            }
            for start in stride(from: 0, to: changes.visits.count, by: batch) {
                let part = changes.visits[start..<min(start + batch, changes.visits.count)]
                try await index.indexAppEntities(part.map { VisitEntity($0, thumb: $0.thumbName.flatMap { thumbs[$0] }) })
            }
            try write(changes.after)
            return true
        } catch {
            return nil
        }
    }

    private nonisolated static func write(_ prints: Findable.Fingerprints) throws {
        try JSONEncoder().encode(prints).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @concurrent
    private nonisolated static func clear() async -> Bool {
        do {
            let index = CSSearchableIndex.default()
            try await index.deleteAppEntities(ofType: VisitEntity.self)
            try await index.deleteAppEntities(ofType: PlaceEntity.self)
            try? FileManager.default.removeItem(at: file)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Asked by Siri and Shortcuts

    /// What they may choose from. Nothing with the switch off.
    func cards() async -> Findable.Cards {
        guard mayWrite, let app, let journal = try? await app.openJournal().personal else { return .init() }
        await app.loadCatalogue()
        return (try? await journal.findable(catalogue: app.catalogue)) ?? .init()
    }

    func thumb(_ name: String?) -> URL? { name.flatMap { app?.moments.url(named: $0) } }

    // MARK: - Opened

    /// Something was chosen outside the app, which may have started it.
    func open(_ errand: Errand) {
        self.errand = errand
        follow()
    }

    /// Goes there, once there is a ledger on screen.
    func follow() {
        guard let app, let errand else { return }
        switch app.phase {
        case .opening, .failed: return
        case .getStarted: return self.errand = nil
        case .ready: break
        }
        // The pick is worked out for the map, which may not have opened yet. The
        // round comes back here once it knows.
        if case .pick = errand, !app.isDemo, app.round.loaded != .personal {
            app.tab = .map
            Task { await app.round.load() }
            return
        }
        // Spotlight only knows the user's own. Showing that comes back here.
        if app.isDemo {
            Task { await app.startPersonal() }
            return
        }
        self.errand = nil
        FrontScreen.clear()
        switch errand {
        case .place(let id):
            app.showPlace(id)
        case .visit(let id):
            app.visitToShow = id
            app.tab = .journal
        case .dish(let name):
            app.searchToShow = name
            app.tab = .journal
        case .pick:
            app.tab = .map
            if let today = app.round.coming.first(where: { app.calendar.isDateInToday($0.day) }) { app.showPlace(today.place.id) }
        }
    }
}
