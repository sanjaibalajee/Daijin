import DaijinCore
import Foundation
import Observation
import UIKit
import WidgetKit

/// Keeps the widget's folder in step with the app, and opens what was tapped there.
///
/// Only the user's own ledger is ever written. While the sample is on screen
/// the folder stays as it was, so no pretend friend reaches the Home Screen.
/// Every write happens at once and on the main actor, after a look at whether
/// it is still wanted: signing out can't be overtaken by a photo on its way.
@Observable
final class WidgetCourier {
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let shelf: WidgetShelf?
    @ObservationIgnored private var writing: Task<Void, Never>?
    /// Goes up whenever what is being prepared may no longer be written.
    @ObservationIgnored private var turn = 0
    /// Tapped on the widget, and not opened yet.
    @ObservationIgnored private var link: WidgetLink?

    /// The long edge of a picture in the widget, in pixels. A widget has little memory.
    private static let edge: CGFloat = 720

    init(shelf: WidgetShelf?) { self.shelf = shelf }

    func attach(to app: AppModel) { self.app = app }

    // MARK: - Keeping up

    /// Friends, the journal or the week's picks may have changed. Several
    /// changes in a row are written once.
    func changed() {
        guard shelf != nil, isPersonal else { return }
        turn += 1
        let turn = turn
        writing?.cancel()
        writing = Task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            await write(turn)
        }
    }

    /// The app is about to be suspended: what was noted still gets there.
    func finish() async { await writing?.value }

    /// Someone signed out, or a friend was removed or blocked. Whatever friends
    /// had there goes now, and what is left to show is worked out after.
    func forgetFriends() {
        stop()
        if let shelf, let old = shelf.read(), old.hasFriends { put(old.withoutFriends, on: shelf) }
        changed()
    }

    /// Everything was erased.
    func forget() {
        stop()
        link = nil
        guard let shelf else { return }
        shelf.removeAll()
        reload()
    }

    private func stop() {
        turn += 1
        writing?.cancel()
        writing = nil
    }

    private var isPersonal: Bool {
        guard let app else { return false }
        return app.ledger == .personal && app.phase != .getStarted && !app.isErasing
    }

    private func write(_ turn: Int) async {
        guard let shelf else { return }
        let old = shelf.read() ?? WidgetSnapshot()
        guard let draft = await draft(after: old, asked: await askedFriends()) else { return }
        for (name, moment) in draft.moments where !shelf.hasPicture(name) {
            guard let image = await picture(of: moment), let data = await Self.jpeg(image) else { continue }
            guard self.turn == turn, isPersonal else { return }
            try? shelf.write(picture: data, named: name)
        }
        guard self.turn == turn, isPersonal, draft.snapshot != old else { return }
        put(draft.snapshot, on: shelf)
    }

    private func put(_ snapshot: WidgetSnapshot, on shelf: WidgetShelf) {
        // Half a snapshot would show what should be gone, so then there is none.
        do { try shelf.write(snapshot) } catch { shelf.removeAll() }
        reload()
    }

    private func reload() { WidgetCenter.shared.reloadTimelines(ofKind: WidgetShelf.kind) }

    // MARK: - What there is to show

    private struct Draft {
        var snapshot: WidgetSnapshot
        /// The photo behind each picture it names.
        var moments: [String: Moment] = [:]
    }

    /// What the widget would show now, from the ledger on screen. For Settings,
    /// where the sample shows its own and nothing is written.
    func preview() async -> (content: WidgetSnapshot.Content, picture: UIImage?) {
        guard let app, let draft = await draft(after: WidgetSnapshot()) else { return (.cat, nil) }
        #if DEBUG
        let choice = WidgetDebug.choice(from: draft.snapshot)
        #else
        let choice = WidgetChoice.newest
        #endif
        let content = draft.snapshot.content(choice, at: app.clock, calendar: app.calendar)
        guard let moment = content.photo.flatMap({ draft.moments[$0] }) else { return (content, nil) }
        return (content, await picture(of: moment))
    }

    /// The friends that widgets on the Home Screen are about.
    private func askedFriends() async -> Set<SocialProfile.ID> {
        let placed: [WidgetInfo] = await withCheckedContinuation { answer in
            WidgetCenter.shared.getCurrentConfigurations { answer.resume(returning: (try? $0.get()) ?? []) }
        }
        return Set(placed.compactMap { widget in
            guard case .friend(let id)? = widget.widgetConfigurationIntent(of: VisitWidgetIntent.self)?.choice else { return nil }
            return id
        })
    }

    /// - Parameters:
    ///   - old: What stands there, for the parts nobody knows yet, such as
    ///     friends while their file is still being opened.
    ///   - asked: Friends a widget is about, whose pictures come first.
    private func draft(after old: WidgetSnapshot, asked: Set<SocialProfile.ID> = []) async -> Draft? {
        guard let app, let journal = app.isDemo ? app.journal : app.personalJournal else { return nil }
        let now = app.clock, today = app.calendar.startOfDay(for: now)
        guard let visits = try? await journal.visits(), let places = try? await journal.places() else { return nil }
        var draft = Draft(snapshot: WidgetSnapshot(friend: old.friend, picks: old.picks, friends: old.friends, earlier: old.earlier))

        // Somebody else may be looking at this screen, so only what every friend may see is on it. An "Only me"
        // visit stays in the app, also one that is so by itself, such as a bar, and one for close friends too.
        let shown = visits.filter { $0.audience == .friends }
        let names = Dictionary(places.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let found = await Self.memories(in: shown, names: names, from: today, calendar: app.calendar)
        draft.snapshot.memories = found.ofTheDay
        draft.snapshot.around = found.around
        draft.moments = found.moments
        if let newest = WidgetSnapshot.newestOwn(in: shown, now: now), let moment = newest.moment {
            let picture = Self.name(moment)
            draft.moments[picture] = moment
            draft.snapshot.own = .init(id: newest.id, place: newest.placeID.flatMap { names[$0] }, photo: picture, startedAt: newest.startedAt)
        }

        if app.round.loaded == journal.kind {
            draft.snapshot.picks = app.round.coming.map { .init(id: $0.place.id, name: $0.place.name, area: $0.place.neighbourhood, day: $0.day) }
        }

        switch app.social.phase {
        case .ready where app.social.me != nil:
            draft.snapshot.friend = nil
            draft.snapshot.friends = []
            draft.snapshot.earlier = []
            await add(friendsOf: app.social, asked: asked, to: &draft, now: now)
            #if DEBUG
            if QuietDebug.isOn { (draft.snapshot.friend, draft.snapshot.memories, draft.snapshot.picks) = (nil, [], []) }
            #endif
            await add(quietDaysOf: app, to: &draft, from: today)
        case .opening, .ready:
            break
        case .unavailable, .signedOut, .unfinished, .unreachable:
            draft.snapshot.friend = nil
            draft.snapshot.friends = []
            draft.snapshot.earlier = []
        }
        return draft
    }

    private nonisolated struct Memories: Sendable {
        var ofTheDay: [WidgetSnapshot.Memory] = []
        var around: [WidgetSnapshot.Memory] = []
        /// The photo behind each picture they name.
        var moments: [String: Moment] = [:]
    }

    /// A photo for each of the coming days, away from the main thread.
    @concurrent
    private nonisolated static func memories(
        in visits: [Visit], names: [Place.ID: String], from today: Date, calendar: Calendar
    ) async -> Memories {
        var found = Memories()
        let days = PhotoDays(visits, calendar: calendar)
        for offset in 0..<WidgetSnapshot.days {
            guard !Task.isCancelled, let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let ofThisDay = days.memory(on: day)
            guard let memory = ofThisDay ?? days.memory(around: day), let moment = memory.visit.moment
            else { continue }
            let picture = name(moment)
            found.moments[picture] = moment
            let entry = WidgetSnapshot.Memory(
                id: memory.visit.id, monthsAgo: memory.monthsAgo, place: memory.visit.placeID.flatMap { names[$0] }, photo: picture, day: day
            )
            if ofThisDay == nil { found.around.append(entry) } else { found.ofTheDay.append(entry) }
        }
        return found
    }

    /// The newest visit whose picture is here, or can be fetched now, and the
    /// newest of each friend for widgets about one of them.
    private func add(friendsOf social: SocialModel, asked: Set<SocialProfile.ID>, to draft: inout Draft, now: Date) async {
        let feed = social.weeks.flatMap(\.items), friends = Set(social.shownFriends.map(\.id)), hidden = social.muted.union(social.blocked.map(\.id))
        for item in WidgetSnapshot.candidates(in: feed, friends: friends, leavingOut: hidden, now: now).prefix(3) {
            guard let visit = await visit(item, social, in: &draft) else { continue }
            draft.snapshot.friend = visit
            break
        }
        let recent = WidgetSnapshot.candidates(in: feed, friends: friends, leavingOut: hidden, now: now, freshFor: WidgetSnapshot.friendFreshness)
        var visits: [SocialProfile.ID: WidgetSnapshot.FriendVisit] = [:]
        for item in WidgetSnapshot.newestByFriend(recent, asked: asked) { visits[item.author.id] = await visit(item, social, in: &draft) }
        draft.snapshot.friends = social.shownFriends.filter { !hidden.contains($0.id) }
            .sorted { ($0.firstName, $0.id.rawValue) < ($1.firstName, $1.id.rawValue) }
            .map { .init(id: $0.id, firstName: $0.firstName, visit: visits[$0.id]) }
    }

    /// A friend's visit from before for today and tomorrow, where there would
    /// be only the cat. The store leaves out whoever is muted or hidden.
    private func add(quietDaysOf app: AppModel, to draft: inout Draft, from today: Date) async {
        let calendar = app.calendar
        for offset in 0..<WidgetSnapshot.quietDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let hasOther = (draft.snapshot.memories.map(\.day) + draft.snapshot.picks.map(\.day)).contains { calendar.isDate($0, inSameDayAs: day) }
            guard !hasOther, let quiet = await app.lookBack(on: day), let found = await visit(quiet.item, app.social, in: &draft) else { continue }
            draft.snapshot.earlier.append(.init(
                id: found.id, firstName: found.firstName, place: found.place, photo: found.photo, visitedAt: quiet.item.visit.visitedAt,
                isTogether: quiet.kind == .table, day: day
            ))
        }
    }

    /// `nil` while its picture can't be had.
    private func visit(_ item: FeedItem, _ social: SocialModel, in draft: inout Draft) async -> WidgetSnapshot.FriendVisit? {
        guard let moment = item.moment, await picture(of: moment) != nil else { return nil }
        let picture = Self.name(moment)
        draft.moments[picture] = moment
        return .init(id: item.id, firstName: item.author.firstName, place: placeName(of: item, social), photo: picture, visibleAt: item.visit.visibleAt)
    }

    /// The place as the user, the author or the starter places call it. What
    /// Apple answered is never written down, so it isn't asked here.
    private func placeName(of item: FeedItem, _ social: SocialModel) -> String? {
        let spot = SharedSpot(item)
        let seed = spot.reference.provider == .seed ? spot.reference.providerPlaceID.flatMap { app?.catalogue.place(id: $0) } : nil
        return social.own(spot)?.name ?? item.placeName ?? seed?.name
    }

    // MARK: - Pictures

    private nonisolated static func name(_ moment: Moment) -> String { SocialPaths.uuid(named: "widget." + moment.fileName) + ".jpg" }

    private func picture(of moment: Moment) async -> UIImage? {
        await app?.moments.photo(of: moment, side: Self.edge / UITraitCollection.current.displayScale)
    }

    /// Only the pixels, like every copy the app makes of a photo.
    @concurrent
    private nonisolated static func jpeg(_ image: UIImage) async -> Data? { image.jpegData(compressionQuality: 0.8) }

    // MARK: - Tapped

    /// The widget was tapped, which may have started the app.
    func open(_ link: WidgetLink) {
        self.link = link
        follow()
    }

    /// Opens what was tapped, once there is a ledger on screen.
    func follow() {
        guard let app, let link else { return }
        switch app.phase {
        case .opening, .failed: return
        case .getStarted: return self.link = nil
        case .ready: break
        }
        // The widget is about the user's own. Showing that comes back here.
        if app.isDemo {
            Task { await app.startPersonal() }
            return
        }
        self.link = nil
        FrontScreen.clear()
        switch link {
        case .friendVisit(let id):
            guard app.social.isOffered else { return }
            app.social.visitToShow = id
            app.tab = .friends
        case .visit(let id):
            app.visitToShow = id
            app.tab = .journal
        case .pick(let id):
            app.showPlace(id)
        }
    }
}

#if DEBUG
/// `-widgetShows memories`, or `friend`, or a friend's first name: what the
/// widget in Settings is about.
enum WidgetDebug {
    static func choice(from snapshot: WidgetSnapshot) -> WidgetChoice {
        guard let asked = UserDefaults.standard.string(forKey: "widgetShows") else { return .newest }
        if asked == "memories" { return .memories }
        let friend = snapshot.friends.first { $0.firstName.localizedCaseInsensitiveCompare(asked) == .orderedSame }
            ?? snapshot.friends.first { $0.visit != nil } ?? snapshot.friends.first
        return friend.map { .friend($0.id) } ?? .newest
    }
}
#endif
