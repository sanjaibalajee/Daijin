import DaijinCore
import Foundation
import Observation
import UIKit

/// Friends, as the screens see them: who is signed in, what friends shared,
/// who asks, and where the user's own visits stand.
///
/// The sample ledger has pretend friends of its own (`SampleFriends`); the
/// user's own ledger talks to the real server when the build has one. The two
/// never share a file, a picture or a session. Nothing in here has ever seen
/// an amount: it is handed the journal and never the ledger.
@Observable
final class SocialModel {
    enum Phase: Equatable {
        /// Not read yet.
        case opening
        /// This build has no server, so there is nobody to be friends with.
        case unavailable
        case signedOut
        /// Signed in, with a step of the sign-in still to do.
        case unfinished
        /// Signed in, but the server has to say who this is before anything shows.
        case unreachable
        case ready
    }

    /// The steps after Apple's sheet, in order.
    enum Step: Hashable {
        case adult, agreement, name, earlier
    }

    /// A sign-in under way. While there is one, its screens are in front.
    struct Setup: Equatable {
        var first: Step
        var adultConfirmedAt: Date?
        /// Has been here before, so only the question about earlier visits is left.
        var isReturning: Bool { first == .earlier }
        /// Visits in the journal that friends would see if the user says so.
        var earlierCount = 0
    }

    private(set) var phase = Phase.opening
    private(set) var setup: Setup?
    private(set) var isSigningIn = false
    /// The user's own profile, once there is one.
    private(set) var me: MyProfile?
    private(set) var weeks: [FeedWeek] = []
    /// The same weeks as Friends shows them, with everyone at one table together.
    private(set) var tables: [FeedGroupWeek] = []
    /// There are visits older than the ones in `weeks`.
    private(set) var hasEarlier = false
    /// The user's own photos at those tables, as the journal has them.
    private(set) var ownMoments: [SharedVisit.ID: Moment] = [:]
    private(set) var friends: [SocialProfile] = []
    private(set) var incoming: [FriendRequest] = []
    private(set) var outgoing: [FriendRequest] = []
    private(set) var blocked: [BlockedProfile] = []
    /// Friends whose visits stay on their own page.
    private(set) var muted: Set<SocialProfile.ID> = []
    /// People the user reported, of whom nothing shows, the last one first.
    private(set) var hidden: [HiddenPerson] = []
    /// Friends on the user's own list. None of them knows.
    private(set) var closeFriends: Set<SocialProfile.ID> = []
    /// Paws, wants, new friends, and what they did with plans, notes and replies, newest first.
    private(set) var activity: [SocialActivity] = []
    /// What came since the user last looked, by kind.
    private(set) var news = SocialBadge()
    /// The session ended by itself, and the page says so once.
    private(set) var wasSignedOut = false
    /// The user signed out or deleted the account just now.
    private(set) var hasLeft = false
    /// The account page was asked for from another tab. Friends shows it and clears this.
    var wantsAccount = false
    /// Something another part of the app wants shown. Friends shows it and clears this.
    var asked: FriendsAsk?
    /// A friend's visit the widget wants shown. The feed takes it and clears it.
    var visitToShow: SharedVisit.ID?
    /// Someone whose code was opened, until their page has been shown.
    private(set) var invited: String?
    /// The last read didn't get through. What is on screen is from before.
    private(set) var isOffline = false
    /// Changes whenever anything here might have. Views that ask for more reload when it does.
    private(set) var revision = 0
    /// What Apple answered about places friends went to, by its identifier.
    /// Asked again after every launch and never written down.
    private(set) var appleAnswers: [String: AppleAnswer] = [:]
    /// The user's own places, for telling that a friend went to one of them.
    private(set) var ownPlaces: [Place] = []
    /// The journal's visit behind each one shared from this iPhone.
    private(set) var ownVisits: [SharedVisit.ID: Visit.ID] = [:]

    /// One open connection: a file, a server and what carries between them.
    struct Line {
        let kind: LedgerKind
        let store: SocialStore
        let backend: any SocialBackend
        let sync: SocialSync
    }

    @ObservationIgnored private(set) weak var app: AppModel?
    @ObservationIgnored private(set) var line: Line?
    /// The user's own line, kept while the sample is on screen.
    @ObservationIgnored private var personal: Line?
    @ObservationIgnored private var vault: SocialVault?
    @ObservationIgnored private var openingVault: Task<SocialVault, any Error>?
    /// Work happens one piece after another, so two reads never cross.
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var noting: Task<Void, Never>?
    /// The server took something that its answers don't hold yet.
    @ObservationIgnored private var isSettling = false
    @ObservationIgnored private var settles = 0
    /// Which ledger is on screen, counted, so an answer for the last one is dropped.
    @ObservationIgnored private(set) var turn = 0
    /// Plans, left notes, replies and favourites: `SocialModel+Together`.
    var together = TogetherState()
    /// Says on the lock screen what friends did, if the user wants that.
    let notices: FriendNotices
    /// Has Apple bring them while Daijin is closed, in a build that may.
    let pushes: PushDesk
    /// Envelopes already opened here, and the reminder before a plan.
    let keeper: TogetherKeeper
    @ObservationIgnored private let hasServer: Bool
    @ObservationIgnored private let journalDirectory: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let looks: FriendLooks

    private static let askEarlierKey = "social.askEarlier"
    private static let joinedKey = "social.joinedAt"
    private static let adultKey = "social.adultAt"
    private static let consentKey = "social.consentAt"
    /// The sample's answers and saved places, which never mix with the user's own.
    @ObservationIgnored private var sampleAnswers: [String: Date] = [:]
    @ObservationIgnored private var sampleWants: Set<String> = []
    @ObservationIgnored private var samplePaws = PawLog()
    private static let wantsKey = "social.wantedPlaces"
    private static let pawsKey = "social.pawsSeen"
    private static let invitedKey = "social.invited"
    private static let feedStep = 300
    /// How many visits the feed holds by now. Its end asks for more.
    @ObservationIgnored private var feedLimit = SocialModel.feedStep

    init(configuration: LaunchConfiguration) {
        journalDirectory = configuration.journalDirectory
        defaults = configuration.defaults
        notices = FriendNotices(defaults: configuration.defaults)
        pushes = PushDesk(defaults: configuration.defaults)
        looks = FriendLooks(defaults: configuration.defaults)
        keeper = TogetherKeeper(defaults: configuration.defaults)
        invited = configuration.defaults.string(forKey: Self.invitedKey)
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        hasServer = environment["DAIJIN_FAKE_FRIENDS"]?.isEmpty == false
            // A test ledger never reaches a real server.
            || environment["DAIJIN_TEST_LEDGER"] == nil && SupabaseSocial.isConfigured
        #else
        hasServer = SupabaseSocial.isConfigured
        #endif
    }

    func attach(to app: AppModel) {
        self.app = app
        pushes.social = self
        // A friend's picture is named by its path on the server.
        app.moments.elsewhere = { [weak self] path in await self?.picture(at: path) }
        app.companionsInYear = { [weak self] in await self?.companions(during: $0) ?? [] }
        #if DEBUG
        FriendsDebug.begin(app)
        #endif
    }

    /// What the tab shows as its number: requests, new visits, and what friends did.
    var badge: Int { phase == .ready ? news.total : 0 }
    /// Friends' visits that came since the feed was last looked at, oldest first.
    var newVisits: [FeedItem] {
        weeks.flatMap(\.items).sorted { $0.visit.visibleAt > $1.visit.visibleAt }.prefix(news.newVisitCount).reversed()
    }
    var picture: String? { me?.avatarPath }
    var handle: String { me?.session.handle ?? "" }
    var displayName: String { me?.session.displayName ?? "" }
    var isSample: Bool { line?.kind == .demo }
    /// Someone has an account here, whether or not the server can be reached.
    var isSignedIn: Bool { [.ready, .unfinished, .unreachable].contains(phase) }
    /// Whether there is a Friends tab: always in the sample, and for the
    /// user's own ledger only in a build that has a server.
    var isOffered: Bool { app?.isDemo == true || hasServer }

    /// The sample lives in its own time.
    var clock: Date { line?.kind == .demo ? app?.now ?? .now : .now }

    // MARK: - Opening

    /// The ledger on screen changed, or was opened.
    func show(_ kind: LedgerKind) {
        close()
        phase = .opening
        Task { await inTurn { await self.open(kind) } }
    }

    private func open(_ kind: LedgerKind) async {
        let turn = turn
        do {
            switch kind {
            case .demo: try await openSample(turn)
            case .personal: try await openPersonal(turn)
            }
        } catch {
            if self.turn == turn { phase = .unreachable }
        }
    }

    /// Nothing is on screen any more. What is stored stays.
    func close() {
        turn += 1
        noting?.cancel()
        line = nil
        setup = nil
        phase = .opening
        forgetScreens()
    }

    private func forgetScreens() {
        me = nil
        weeks = []
        tables = []
        hasEarlier = false
        feedLimit = Self.feedStep
        ownMoments = [:]
        friends = []
        incoming = []
        outgoing = []
        blocked = []
        muted = []
        hidden = []
        closeFriends = []
        activity = []
        news = SocialBadge()
        together = TogetherState()
        isOffline = false
        revision += 1
    }

    /// Beside the journal's folder, and as readable while the iPhone is locked.
    private func openVault() async throws -> SocialVault {
        if let vault { return vault }
        let name = journalDirectory.lastPathComponent
        let folder = name == "Journal" ? "Friends" : name.replacing("-journal", with: "") + "-friends"
        let directory = journalDirectory.deletingLastPathComponent().appending(path: folder, directoryHint: .isDirectory)
        let task = openingVault ?? Task.detached { try SocialVault(directory: directory) }
        openingVault = task
        defer { openingVault = nil }
        let opened = try await task.value
        if vault == nil { vault = opened }
        return vault ?? opened
    }

    /// Pictures made for sending and fetched from friends. The sample has a
    /// folder of its own: signing out there must not empty the real one.
    private func photos(for kind: LedgerKind) -> SharedPhotos {
        let name = journalDirectory.lastPathComponent == "Journal" ? "SharedPhotos" : "SharedPhotos-" + journalDirectory.lastPathComponent
        return SharedPhotos(
            journalDirectory: journalDirectory,
            cache: URL.cachesDirectory.appending(path: kind == .demo ? name + "-sample" : name, directoryHint: .isDirectory)
        )
    }

    /// Pretend friends on a pretend server, with the sample person signed in
    /// already. They start afresh every time the sample opens.
    private func openSample(_ turn: Int) async throws {
        guard let app, let journal = app.journal, journal.kind == .demo else { return }
        let vault = try await openVault()
        try await vault.clearDemo()
        let now = app.now
        let server = SampleFriends.server(now: now, catalogue: app.catalogue)
        let photos = photos(for: .demo)
        let sync = SocialSync(store: vault.demo, backend: server, photos: photos, cache: photos)
        try await sync.signIn(with: SampleFriends.credential, sharingEarlierVisits: true, now: now)
        let me = try await sync.saveProfile(SampleFriends.draft(now: now))
        await SampleFriends.settleIn(on: server, as: me.id, journal: journal, now: now)
        try await sync.pull(now: now)
        // The sample person hasn’t looked for a few days.
        try await vault.demo.markFeedSeen(now: now - 4 * 86_400)
        try await vault.demo.markActivitySeen(now: now - 36 * 3600)
        guard self.turn == turn else { return }
        line = Line(kind: .demo, store: vault.demo, backend: server, sync: sync)
        phase = .ready
        await reload()
    }

    private func openPersonal(_ turn: Int) async throws {
        guard let line = try await personalLine() else {
            if self.turn == turn { phase = .unavailable }
            return
        }
        guard self.turn == turn else { return }
        self.line = line
        // What friends shared is on this iPhone, so it shows before the server answers.
        if let known = try await line.store.session(), known.hasProfile, !stillAsksEarlier(line), self.turn == turn {
            phase = .ready
            await reload()
        }
        await recognise()
        if phase == .ready { await round() }
    }

    private func personalLine() async throws -> Line? {
        if let personal { return personal }
        guard let backend = await personalBackend() else { return nil }
        let vault = try await openVault()
        let photos = photos(for: .personal)
        personal = Line(
            kind: .personal, store: vault.personal, backend: backend,
            sync: SocialSync(store: vault.personal, backend: backend, photos: photos, cache: photos)
        )
        return personal
    }

    private func personalBackend() async -> (any SocialBackend)? {
        guard hasServer else { return nil }
        #if DEBUG
        if let pretend = await SocialRehearsal.backend(for: app) { return pretend }
        #endif
        return SupabaseSocial()
    }

    /// Finds out who is signed in and which screen that means.
    private func recognise() async {
        guard let line else { return }
        let turn = turn
        do {
            let live = try await line.sync.restore(now: clock)
            guard self.turn == turn else { return }
            guard live != nil else { return signedOut(byItself: phase == .ready) }
            var session = try await line.store.session()
            if session?.hasProfile != true {
                // Offline the session comes without a name. Only the server
                // can say that there really is no profile yet.
                try await line.sync.pull(now: clock)
                session = try await line.store.session()
            }
            guard self.turn == turn else { return }
            guard session?.hasProfile == true, !stillAsksEarlier(line) else {
                phase = .unfinished
                return
            }
            phase = .ready
            await reload()
        } catch SocialError.signedOut {
            if self.turn == turn { signedOut(byItself: phase == .ready) }
        } catch {
            guard self.turn == turn else { return }
            // With something to show from before, that stays.
            if phase == .ready { isOffline = true } else { phase = .unreachable }
        }
    }

    /// Signed in, but the question about earlier visits has no answer yet. The sample never asks.
    private func stillAsksEarlier(_ line: Line) -> Bool {
        line.kind == .personal && defaults.bool(forKey: Self.askEarlierKey)
    }

    private func signedOut(byItself: Bool = false) {
        setup = nil
        wasSignedOut = byItself
        hasLeft = false
        // The next to sign in may be someone else: they say their own age and agree themselves.
        if line?.kind == .personal {
            for key in [Self.adultKey, Self.consentKey] { defaults.removeObject(forKey: key) }
            // Nobody gets them now. Signed in again, they are made again.
            photos(for: .personal).copies.removeAll(except: [String]())
            keeper.forgetReminders()
            pushes.stop()
        }
        if line?.kind == .demo { sampleAnswers = [:] }
        asked = nil
        visitToShow = nil
        forgetScreens()
        phase = .signedOut
        placesChanged()
    }

    // MARK: - In turn

    func inTurn(_ work: @escaping () async -> Void) async {
        let before = last
        let task = Task {
            // Calling this one off calls off everything it waits for.
            await withTaskCancellationHandler { await before?.value } onCancel: { before?.cancel() }
            guard !Task.isCancelled else { return }
            await work()
        }
        last = task
        await task.value
    }

    /// The app came to the front.
    func comeForward() {
        keeper.clearDelivered()
        guard phase == .ready || phase == .unreachable else { return }
        Task { await refresh(force: false) }
    }

    /// Reads what is new and sends what waits. Pulling down asks for it, and
    /// then a failure from before isn't waited out.
    func refresh(force: Bool = true) async {
        await inTurn {
            if self.phase == .unreachable {
                // Without a line the files couldn't even be opened, such as on a locked iPhone.
                if self.line == nil, let kind = self.app?.ledger { return await self.open(kind) }
                await self.recognise()
            }
            if self.phase == .ready { await self.round(force: force) }
        }
    }

    private func round(force: Bool = false) async {
        guard let line, let journal = journal(for: line) else { return }
        let turn = turn
        do {
            var isStopped = false
            switch line.kind {
            case .demo:
                try await line.sync.push(now: clock, force: force)
                try await line.sync.pull(now: clock)
                _ = try? await line.sync.openNotes(in: journal, now: clock)
            case .personal:
                let (pulled, pushed) = try await line.sync.refresh(journal: journal, holding: { await self.held }, now: clock, force: force)
                if pushed.stoppedBy == .signedOut { throw SocialError.signedOut }
                isStopped = pulled == nil || pushed.stoppedBy == .offline
                // The answer to what was sent, with the time friends will see it.
                if pushed.confirmed > 0, !isStopped {
                    settle()
                    try await line.sync.pull(now: clock)
                } else if pulled != nil {
                    isSettling = false
                }
                if self.turn == turn { tellDropped(pushed.dropped) }
                if !isStopped { _ = try? await line.sync.openNotes(in: journal, now: clock) }
                // Taken back from another phone: the switch here says so by now.
                if pulled?.withdrawn.isEmpty == false, self.turn == turn { app?.journalChanged() }
                await removeCopies(of: journal)
            }
            guard self.turn == turn else { return }
            isOffline = isStopped
        } catch SocialError.signedOut {
            guard self.turn == turn else { return }
            await recognise()
            return
        } catch SocialError.offline {
            if self.turn == turn { isOffline = true }
        } catch {
            // Tried again with the next round.
        }
        await reload()
    }

    /// Something in the journal changed. Several changes in a row are looked at once.
    func journalChanged() {
        guard phase == .ready else { return }
        noting?.cancel()
        noting = Task {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            await inTurn { await self.takeInJournal() }
        }
    }

    /// The app is leaving the screen. What the journal just said, such as
    /// "Only me", still gets to the server first, if iOS allows the moment.
    func finishBeforeLeaving() async {
        await noting?.value
    }

    /// A visit deleted just now, while its Undo shows. Friends keep it until
    /// the offer is gone: taking it back and sharing it again would cost its
    /// paws and hide it for another two hours.
    private var held: Set<Visit.ID> {
        guard let app, app.ledger == line?.kind else { return [] }
        return app.visitOffer.held
    }

    private func takeInJournal() async {
        guard phase == .ready, let line, let journal = journal(for: line) else { return }
        do {
            switch line.kind {
            case .demo:
                // The offer's end brings this round again.
                guard held.isEmpty else { return }
                guard let server = line.backend as? ScriptedSocial, let account = me else { return }
                if await SampleFriends.follow(journal, on: server, as: account.session.userID, since: account.sharingSince) {
                    try await line.sync.pull(now: clock)
                }
                _ = try? await line.sync.openNotes(in: journal, now: clock)
            case .personal:
                // A note opens for an "Only me" visit as well, and nobody is told.
                _ = try? await line.sync.openNotes(in: journal, now: clock)
                let noted = try await line.sync.noteAll(in: journal, holding: { await self.held }, now: clock)
                // Before anything is sent, so they go without a connection too.
                await removeCopies(of: journal)
                if noted > 0 {
                    // It shows as on its way before it is.
                    await reload()
                    if try await line.sync.push(now: clock).confirmed > 0 {
                        settle()
                        try await line.sync.pull(now: clock)
                    }
                }
            }
        } catch {
            // It is written down, and goes with the next round.
        }
        await reload()
    }

    /// The server leaves the last two seconds out of what it answers, so that
    /// no change slips between two reads. What was just sent, and the visits of
    /// a friend made just now, come with a read after that.
    private func settle() {
        guard let line, line.kind == .personal else { return }
        isSettling = true
        settles += 1
        let turn = turn, mine = settles
        Task {
            try? await Task.sleep(for: .milliseconds(2_500))
            guard self.settles == mine else { return }
            await inTurn {
                guard self.turn == turn, self.phase == .ready else { return self.isSettling = false }
                // Without a connection the next round reads it.
                guard (try? await line.sync.pull(now: self.clock)) != nil else { return }
                if self.settles == mine { self.isSettling = false }
                await self.reload()
            }
        }
    }

    /// Removes the copies made for friends of photos they no longer get: the
    /// visit was deleted, or is "Only me" by now.
    private func removeCopies(of journal: JournalStore) async {
        guard let visits = try? await journal.visits(), let places = try? await journal.places() else { return }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shared = visits.filter { visit in SharePolicy.audience(of: visit, at: visit.placeID.flatMap { byID[$0] }) != .onlyMe }
        photos(for: .personal).copies.removeAll(except: shared.compactMap(\.moment?.fileName))
    }

    /// The journal that belongs to this line, and never the other one.
    func journal(for line: Line) -> JournalStore? {
        line.kind == .demo ? app?.journal.flatMap { $0.kind == .demo ? $0 : nil } : app?.personalJournal
    }

    /// Reads the file again for the screens.
    func reload() async {
        guard let line, phase == .ready else { return }
        let turn = turn, limit = feedLimit, calendar = app?.calendar ?? .autoupdatingCurrent
        // Every read may bring word of a visit taken back on another phone.
        if let journal = journal(for: line), let taken = try? await line.sync.takeWithdrawals(in: journal), !taken.isEmpty, self.turn == turn {
            app?.journalChanged()
        }
        do {
            let me = try await line.store.myProfile()
            let weeks = try await line.store.feed(calendar: calendar, limit: limit)
            let friends = try await line.store.friends()
            let requests = try await line.store.requests()
            let blocked = try await line.store.blocked()
            let muted = try await line.store.muted()
            let hidden = try await line.store.hiddenPeople()
            let close = try await line.store.closeFriends()
            let isPushed = try await line.store.getsPushes()
            let activity = try await line.store.activity()
            let news = try await line.store.badge()
            let places = try await journal(for: line)?.places() ?? []
            let ownVisits = try await line.store.journalVisits()
            let together = try await readTogether(line)
            let (tables, moments) = try await arrange(weeks, on: line)
            guard self.turn == turn, phase == .ready else { return }
            self.me = me
            self.weeks = weeks
            self.tables = tables
            hasEarlier = weeks.reduce(0) { $0 + $1.items.count } >= limit
            ownMoments = moments
            self.friends = friends
            incoming = requests.incoming
            outgoing = requests.outgoing
            self.blocked = blocked
            self.muted = muted
            self.hidden = hidden
            self.closeFriends = close
            self.activity = activity
            self.news = news
            self.together = together
            ownPlaces = places
            self.ownVisits = ownVisits
            revision += 1
            if line.kind == .personal {
                app?.widget.changed()
                notices.keepBells(of: friends)
                await notices.follow(requests: incoming, activity: activity, visits: newVisits, isPushed: isPushed)
                await pushes.follow()
                await keeper.follow(together.plans, now: clock, calendar: calendar)
            }
        } catch {
            // What is on screen stays. The next round reads again.
        }
    }

    /// The end of the feed came into sight, so it goes further back.
    func showEarlier() {
        guard hasEarlier else { return }
        // Asked once, until the next read says whether there is still more.
        hasEarlier = false
        feedLimit += Self.feedStep
        Task { await reload() }
    }

    // MARK: - Signing in and out

    /// Apple's sheet, then the steps that are left. The pretend servers take a
    /// made-up credential, and Apple is never asked.
    func signIn() async {
        guard let line, !isSigningIn else { return }
        isSigningIn = true
        wasSignedOut = false
        hasLeft = false
        defer { isSigningIn = false }
        let turn = turn
        do {
            let credential = if line.backend is ScriptedSocial { SampleFriends.credential } else { try await AppleSignIn.credential() }
            // Another ledger is on screen by now, or everything was erased.
            guard self.turn == turn else { return }
            var result: Result<SocialSession, any Error>?
            // In turn, so erasing or signing out never crosses it.
            await inTurn {
                do {
                    // Earlier visits stay private until the question about them is answered.
                    let session = try await line.sync.signIn(with: credential, sharingEarlierVisits: line.kind == .demo, now: self.clock)
                    if line.kind == .personal {
                        // Written down at once: whatever is on screen when this lands, the question is still to be asked.
                        self.defaults.set(true, forKey: Self.askEarlierKey)
                        self.defaults.set(Date.now, forKey: Self.joinedKey)
                    }
                    result = .success(session)
                } catch {
                    result = .failure(error)
                }
            }
            guard self.turn == turn, let session = try result?.get() else { return }
            if line.kind == .demo, session.hasProfile {
                phase = .ready
                await refresh()
                return
            }
            phase = .unfinished
            await continueSetup()
        } catch {
            if self.turn == turn { tell(error, [.refused: "Daijin couldn’t sign you in. Try again."]) }
        }
    }

    /// Opens the steps, at the first one that is still to do.
    func continueSetup() async {
        guard let line else { return }
        let hasProfile = (try? await line.store.session())?.hasProfile == true
        let count = await earlierCount()
        // Back again with an empty journal: there is nothing to ask about.
        if hasProfile, count == 0 { return await finishSetup(sharingEarlier: false) }
        setup = Setup(first: hasProfile ? .earlier : .adult, earlierCount: count)
    }

    /// Visits with a photo that friends would see if earlier ones are shared.
    private func earlierCount() async -> Int {
        guard let line, let journal = journal(for: line) else { return 0 }
        let places = Dictionary(((try? await journal.places()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ((try? await journal.visits()) ?? []).count { visit in
            SharePolicy.shares(visit, at: visit.placeID.flatMap { places[$0] }, sharingSince: nil, now: .now)
        }
    }

    func confirmAdult() {
        setup?.adultConfirmedAt = .now
        note(.now, for: Self.adultKey)
    }

    func agree() {
        note(.now, for: Self.consentKey)
    }

    private func note(_ date: Date, for key: String) {
        if isSample { sampleAnswers[key] = date } else { defaults.set(date, forKey: key) }
    }

    private func noted(_ key: String) -> Date? {
        isSample ? sampleAnswers[key] : defaults.object(forKey: key) as? Date
    }

    /// The user backs out before the end. Nothing was shared yet.
    func abandonSetup() async {
        setup = nil
        await signOut()
    }

    /// What the server would say to this handle.
    func status(of handle: String) async throws -> HandleStatus {
        guard let line else { throw SocialError.signedOut }
        return try await line.sync.handleStatus(handle)
    }

    /// Gives the profile a picture, or takes it away.
    func setPicture(_ image: UIImage?) async -> Bool {
        var file: URL?
        if let image {
            guard let made = await ProfilePicture.file(from: image) else {
                app?.problem = "Daijin couldn’t use that picture. Try another one."
                return false
            }
            file = made
        }
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        let isDone = await attempt([.refused: "Daijin couldn’t use that picture. Try another one."]) { try await $0.setAvatar(from: file) }
        await reload()
        return isDone
    }

    /// Makes the profile, or changes its handle, name and line.
    ///
    /// - Parameter about: The line about the user. `nil` leaves it as it is.
    func saveProfile(handle: String, name: String, about: String? = nil) async throws {
        guard let line else { throw SocialError.signedOut }
        // When these were said, if that was on this iPhone and in this session.
        // Otherwise the server keeps the times it has.
        let adult = noted(Self.adultKey)
        let consent = noted(Self.consentKey)
        try await line.sync.saveProfile(ProfileDraft(handle: handle, displayName: name, about: about, adultConfirmedAt: adult, consentAt: consent))
        await reload()
    }

    /// The last step: the answer about earlier visits, and in.
    func finishSetup(sharingEarlier: Bool) async {
        guard let line else { return }
        do {
            // Signing in again takes nothing back from friends.
            try await line.sync.setSharesEarlierVisits(sharingEarlier, keepingShared: true, now: joinedAt)
        } catch {
            return tell(error)
        }
        if line.kind == .personal { defaults.removeObject(forKey: Self.askEarlierKey) }
        phase = .ready
        await reload()
        setup = nil
        await refresh()
        if line.kind == .demo { await inTurn { await self.takeInJournal() } }
    }

    /// How many visits from before joining friends would lose if they were kept private now.
    func earlierShared() async -> Int {
        let joined = joinedAt
        return await ownShares().count { $0.visitedAt < joined && $0.visit?.isAudienceChosen != true }
    }

    /// Whether people who search for the handle find the user. The code and
    /// the link do either way.
    func setFindable(_ isFindable: Bool) async {
        _ = await change { try await $0.setFindable(isFindable) }
    }

    /// Changes the answer about visits from before joining.
    func setSharesEarlier(_ shares: Bool) async {
        guard let line else { return }
        guard await attempt([:], { try await $0.setSharesEarlierVisits(shares, now: self.joinedAt) }) else { return }
        await reload()
        guard self.line?.kind == line.kind else { return }
        await inTurn { await self.takeInJournal() }
    }

    private var joinedAt: Date {
        // The sample person joined two weeks ago.
        // When the profile was made, not when this iPhone last signed in.
        isSample ? clock - 14 * 86_400 : me?.session.joinedAt ?? defaults.object(forKey: Self.joinedKey) as? Date ?? clock
    }

    /// Ends the session and removes everything about friends from this iPhone.
    /// The journal and the ledger are other files and stay as they are.
    ///
    /// Work under way is called off, so a bad network doesn't keep the user
    /// signed in. A visit deleted just now can't wait for its Undo any more.
    func signOut() async {
        guard let line else { return }
        app?.endVisitOffer()
        noting?.cancel()
        last?.cancel()
        await inTurn {
            await self.noteLast(on: line)
            try? await line.sync.signOut(now: self.clock)
            self.forgetAnswers(of: line)
            if self.line?.kind == line.kind {
                self.signedOut()
                self.hasLeft = true
            }
        }
    }

    /// Removes the account and everything of it on the server. Says so when
    /// the server can't be reached, because then nothing was removed.
    @discardableResult
    func deleteAccount() async -> Bool {
        guard let line else { return false }
        guard await attempt([.offline: "Daijin couldn’t reach the server, so your account is still there. Try again."], {
            try await $0.deleteAccount()
        }) else { return false }
        forgetAnswers(of: line)
        if self.line?.kind == line.kind {
            signedOut()
            hasLeft = true
        }
        return true
    }

    private func forgetAnswers(of line: Line) {
        guard line.kind == .personal else { return }
        for key in [Self.askEarlierKey, Self.joinedKey, Self.adultKey, Self.consentKey, Self.invitedKey, Self.wantsKey, Self.pawsKey] { defaults.removeObject(forKey: key) }
        invited = nil
        notices.forget()
        looks.forget()
        keeper.forget()
    }

    /// For "erase everything": signs out, then leaves nothing about friends on
    /// this iPhone, the sample's included. The account itself stays on the
    /// server until it is deleted there.
    ///
    /// What is under way is called off first, and the server gets a few
    /// seconds at most: erasing a phone must not wait for a bad network.
    func eraseEverything() async throws {
        close()
        last?.cancel()
        await last?.value
        if let line = try await personalLine() {
            await noteLast(on: line)
            try await line.sync.signOut(now: .now)
            // What the server couldn't be told to remove is all that stays, as
            // identifiers only, for when this person signs in here again.
            try await line.sync.eraseEverything(keepingOwed: true)
            forgetAnswers(of: line)
        } else {
            try await openVault().personal.eraseAllRecords()
        }
        photos(for: .personal).removeAll()
        try await clearSample()
    }

    /// Writes down what the journal says before a session ends: what is to be
    /// taken back is then sent, or kept until the same person signs in again.
    private func noteLast(on line: Line) async {
        guard line.kind == .personal, let journal = journal(for: line) else { return }
        _ = try? await line.sync.noteAll(in: journal, now: .now)
    }

    /// The sample was cleared, and its pretend friends go with it.
    func clearSample() async throws {
        if line?.kind == .demo { close() }
        samplePaws = PawLog()
        try await openVault().clearDemo()
        photos(for: .demo).removeAll()
    }

    // MARK: - People

    func find(_ handle: String) async throws -> [SocialProfile] {
        guard let line else { throw SocialError.signedOut }
        return try await line.sync.findProfiles(handlePrefix: handle)
    }

    enum Tie {
        case friend, askedMe, askedByMe, stranger
    }

    func tie(with id: SocialProfile.ID) -> Tie {
        if friends.contains(where: { $0.id == id }) { return .friend }
        if incoming.contains(where: { $0.id == id }) { return .askedMe }
        return outgoing.contains { $0.id == id } ? .askedByMe : .stranger
    }

    @discardableResult
    func ask(_ id: SocialProfile.ID) async -> Bool {
        await change([
            .refused: "You can’t ask them right now. Try again in a few days.",
            .notFound: "They’re no longer on Daijin.",
        ]) { try await $0.requestFriend(id, now: self.clock) }
    }

    @discardableResult
    func accept(_ id: SocialProfile.ID) async -> Bool {
        let isDone = await change([.notFound: "They took their request back."]) { try await $0.acceptFriend(id, now: self.clock) }
        if isDone { settle() }
        return isDone
    }

    /// Unfriends, declines, or takes a request back.
    @discardableResult
    func remove(_ id: SocialProfile.ID) async -> Bool {
        defer { placesChanged() }
        return await change { try await $0.removeFriend(id, now: self.clock) }
    }

    @discardableResult
    func block(_ id: SocialProfile.ID) async -> Bool {
        defer { placesChanged() }
        return await change { try await $0.block(id, now: self.clock) }
    }

    @discardableResult
    func unblock(_ id: SocialProfile.ID) async -> Bool {
        await change { try await $0.unblock(id, now: self.clock) }
    }

    /// Friends' places come and go with them, also from reminders already set,
    /// whichever tab is in front. So does what the widget has of them.
    func placesChanged() {
        if !isSample { app?.widget.forgetFriends() }
        Task { await app?.round.load() }
    }

    /// The report's page closed. Only now does the visit it stood on go.
    func reportClosed() async { await reload() }

    func refreshBlocked() async {
        guard let line, (try? await line.sync.refreshBlocked()) != nil else { return }
        await reload()
    }

    /// Whether the moderator was told. What was reported is hidden from then
    /// on, and with a report of a profile everything of that person.
    ///
    /// - Parameter person: Whom a report of a profile is about.
    func report(_ report: SocialReport, of person: SocialProfile? = nil) async -> Bool {
        let isSent = await attempt([
            .refused: "That report wasn’t accepted. You may have sent many today.",
            .notFound: "That’s no longer there, so there is nothing to report.",
        ]) { try await $0.report(report, of: person, now: self.clock) }
        if isSent, person != nil { placesChanged() }
        return isSent
    }

    /// Everything a person's page shows, or `nil` for someone this phone
    /// doesn't know.
    func page(of id: SocialProfile.ID) async -> FriendPage? {
        guard let line else { return nil }
        return try? await line.store.friendPage(id)
    }

    /// Gives a paw, or takes it back. It shows at once and is sent after.
    /// `false` when it could not be given.
    @discardableResult
    func setPaw(_ isOn: Bool, on id: SharedVisit.ID) async -> Bool {
        guard let line, await attempt([.notFound: "That visit is no longer there."], { try await $0.setPaw(isOn, on: id, now: self.clock) }) else { return false }
        await reload()
        await inTurn { _ = try? await line.sync.push(now: self.clock) }
        return true
    }

    /// Says "I want to go there too": the friend hears of it, and the place is
    /// on the user's own list. Taken back, both are gone.
    func setWant(_ isOn: Bool, on item: FeedItem) async {
        guard let line, let app else { return }
        let spot = SharedSpot(item)
        var place = keepable(spot)
        if isOn, place == nil {
            await lookUp(spot.appleID)
            place = keepable(spot)
        }
        guard self.line?.kind == line.kind else { return }
        // The friend isn't told of a place the user then doesn't have.
        if isOn, place == nil {
            app.problem = "Daijin doesn’t know that place yet. Try again when you’re online."
            return
        }
        guard await attempt([.notFound: "That visit is no longer there."], { try await $0.setWant(isOn, on: item.id, now: self.clock) }) else { return }
        if let place {
            if isOn {
                let wasSaved = (try? await app.journal?.savedPlaces().contains { $0.id == place.id }) ?? false
                if !wasSaved, await app.wantToGo(place) { wants.insert(place.id.rawValue) }
            } else if wants.contains(place.id.rawValue),
                      await !isWanted(place) {
                // Only what this put on the list. A place saved before stays.
                await app.noLongerWantToGo(place.id)
            }
        }
        await reload()
        await inTurn { _ = try? await line.sync.push(now: self.clock) }
    }

    /// The user looks at one of their own visits. Returns those whose paw on it
    /// they hadn't seen, and remembers that now they have.
    func look(at paws: [SocialProfile], on visit: Visit.ID) -> [SocialProfile] {
        var log = isSample ? samplePaws : defaults.data(forKey: Self.pawsKey).flatMap { try? JSONDecoder().decode(PawLog.self, from: $0) } ?? PawLog()
        let new = Set(log.look(at: paws.map(\.id), on: visit))
        guard !new.isEmpty else { return [] }
        if isSample { samplePaws = log } else if let data = try? JSONEncoder().encode(log) { defaults.set(data, forKey: Self.pawsKey) }
        return paws.filter { new.contains($0.id) }
    }

    /// Places that are on the "Want to go" list because of a friend's visit.
    var wants: Set<String> {
        get { isSample ? sampleWants : Set(defaults.stringArray(forKey: Self.wantsKey) ?? []) }
        set { if isSample { sampleWants = newValue } else { defaults.set(newValue.sorted(), forKey: Self.wantsKey) } }
    }

    /// The feed was on screen: everything in it was seen.
    func markSeen() async {
        guard let newest = weeks.flatMap(\.items).map(\.visit.visibleAt).max() else { return }
        await markSeen(upTo: newest)
    }

    /// Visits that friends could see by `moment` were looked at. By the
    /// server's time and not the phone's, or one still on its way would never
    /// count as new. What is on screen stays as it is.
    func markSeen(upTo moment: Date) async {
        guard let line, news.newVisitCount > 0 else { return }
        try? await line.store.markFeedSeen(now: moment)
        if let left = try? await line.store.badge(), self.line?.kind == line.kind { news.newVisitCount = left.newVisitCount }
    }

    func markActivitySeen() async {
        guard let line, news.newActivityCount > 0 else { return }
        try? await line.store.markActivitySeen(now: clock)
        if self.line?.kind == line.kind { news.newActivityCount = 0 }
    }

    /// The journal's visit behind one that friends see.
    func ownVisit(_ id: SharedVisit.ID) async -> Visit.ID? {
        guard let line, let journal = journal(for: line) else { return nil }
        return try? await journal.visits().first { SocialPaths.remoteID(for: $0.id) == id }?.id
    }

    // MARK: - Invitations

    /// Someone's code was opened. Their page shows as soon as there is one to
    /// show, which may be after signing in. Nobody is asked by this.
    func take(_ invite: FriendInvite) {
        guard isOffered else {
            app?.problem = "Friends isn’t part of this version of Daijin yet."
            return
        }
        invited = invite.handle
        defaults.set(invite.handle, forKey: Self.invitedKey)
        // The sample's friends are made up. A real one waits for the user's own.
        if app?.isDemo == true {
            app?.problem = "This is the sample. @\(invite.handle) is waiting in your own ledger."
        } else {
            app?.tab = .friends
        }
    }

    /// The person behind the code, once.
    func openInvited() async -> SocialProfile? {
        guard line?.kind == .personal, phase == .ready, setup == nil, let handle = invited else { return nil }
        do {
            guard let line else { return nil }
            // Also someone who isn't found by searching: the code is from them.
            let person = try await line.sync.invitedProfile(handle: handle)
            forgetInvited()
            if person == nil, handle != self.handle { app?.problem = "Nobody is called @\(handle) on Daijin." }
            return person
        } catch {
            if error is CancellationError { return nil }
            // Kept until there is a connection. The page already says there is none.
            if !(isOffline && error as? SocialError == .offline) { tell(error) }
            return nil
        }
    }

    private func forgetInvited() {
        invited = nil
        defaults.removeObject(forKey: Self.invitedKey)
    }

    // MARK: - In the background

    /// iOS lent the app a moment. Reads what is new, and says so if asked to.
    func refreshInBackground() async {
        guard notices.isListening, hasServer, let app, app.ledger == .personal else { return }
        if line == nil {
            // On a locked iPhone the ledger stays shut, and Friends can still be read.
            guard (try? await app.openJournal()) != nil else { return }
            await withTaskCancellationHandler {
                await inTurn { if self.line == nil { await self.open(.personal) } }
            } onCancel: {
                Task { @MainActor in self.last?.cancel() }
            }
        } else {
            // iOS wants the moment back: whatever is under way stops there.
            await withTaskCancellationHandler { await refresh(force: false) } onCancel: { Task { @MainActor in self.last?.cancel() } }
        }
        await app.widget.finish()
    }

    // MARK: - Pictures and places

    /// The file of a friend's picture, fetched the first time.
    private func picture(at path: String) async -> MomentFiles.Fetched? {
        guard let line else { return nil }
        // Away from Wi-Fi the thumbnail stands in, unless the photo is here already.
        if app?.preferences.prefersSmallPhotos == true, let small = SocialPaths.thumb(ofPhoto: path),
           !FileManager.default.fileExists(atPath: photos(for: line.kind).file(for: path).path(percentEncoded: false)) {
            return (try? await line.sync.photo(at: small)).map { .init(url: $0, isStandIn: true) }
        }
        return (try? await line.sync.photo(at: path)).map { .init(url: $0) }
    }

    /// What friends' pictures take on this iPhone, and the copies made to send.
    func photoSizes() async -> (friends: Int64, copies: Int64) {
        let photos = photos(for: app?.ledger ?? .personal)
        let friends = await FileSizes.total(of: photos.friends.directory), all = await FileSizes.total(of: photos.cache)
        return (friends, max(0, all - friends))
    }

    /// Friends' pictures leave this iPhone. Each comes again when it is looked at.
    func clearFriendsPhotos() async {
        await photos(for: app?.ledger ?? .personal).friends.removeAllCached()
        app?.moments.forgetPictures()
    }

    /// Asks Apple what one of its places is called and where it is.
    func lookUp(_ appleID: String?) async {
        guard let appleID, appleAnswers[appleID] == nil, let answer = await AppleAnswer.fetch(appleID) else { return }
        appleAnswers[appleID] = answer
    }

    /// Friends who have been to a place, for a page about it.
    func companions(at place: Place) async -> [PlaceCompanion] {
        guard phase == .ready, let line else { return [] }
        return (try? await line.store.companions(at: place)) ?? []
    }

    // MARK: - The user's own visits

    /// Where one of the user's own visits stands.
    enum Sharing: Equatable {
        /// Nobody is signed in, so there is nobody to share with.
        case off
        case onlyYou
        /// Friends could see it, and don't: no photo, no place, or from before joining.
        case notShared
        /// Not with the server yet.
        case sending
        /// The server won't take it as it is. Nothing is sent until it changes
        /// or the user asks. Friends may still see it as it was before.
        case refused(hasEarlier: Bool)
        /// Friends don't see it, after reports.
        case hidden
        /// Nobody sees anything of the user's while the account is stopped.
        case suspended
        case waiting(until: Date)
        /// Friends see it, and these gave it a paw.
        case shared(paws: [SocialProfile])
        /// Being taken back.
        case removing
    }

    /// One of the user's own visits the way friends see it.
    struct OwnShare: Identifiable {
        var id: SharedVisit.ID
        var moment: Moment?
        var spot: SharedSpot
        /// The journal's visit, when this iPhone has it.
        var visit: Visit?
        var visitedAt: Date
        var note: String
        var sharing: Sharing
        /// Only close friends see it.
        var isClose = false
    }

    func sharing(of visit: Visit) async -> Sharing {
        guard phase == .ready, let line, let journal = journal(for: line), let me else { return .off }
        let place: Place? = if let id = visit.placeID { try? await journal.place(id) } else { nil }
        let status = (try? await line.store.shareStatus(of: visit.id)) ?? .notShared
        if status == .removing { return .removing }
        guard SharePolicy.audience(of: visit, at: place) != .onlyMe else { return .onlyYou }
        let remote = SocialPaths.remoteID(for: visit.id)
        let known = (try? await line.store.friendPage(me.session.userID))?.visits.first { $0.id == remote }
        if let held = Self.held(status, hasEarlier: known != nil) { return held }
        if let known { return sharing(of: known) }
        return status == .waiting || (status == .shared && isSettling) ? .sending : .notShared
    }

    /// Why friends don't see a visit as it is now, if something keeps it from them.
    private static func held(_ status: ShareStatus, hasEarlier: Bool) -> Sharing? {
        switch status {
        case .removing: .removing
        case .refused: .refused(hasEarlier: hasEarlier)
        case .hidden: .hidden
        case .suspended: .suspended
        case .notShared, .waiting, .shared: nil
        }
    }

    private func sharing(of item: FeedItem) -> Sharing {
        if isSuspended { return .suspended }
        guard item.visit.visibleAt <= clock else { return .waiting(until: item.visit.visibleAt) }
        return .shared(paws: item.visit.reactions.filter { $0.kind == .paw }.compactMap { paw in friends.first { $0.id == paw.userID } })
    }

    /// Everything of the user's that friends see or soon will, newest first.
    func ownShares() async -> [OwnShare] {
        guard phase == .ready, let line, let journal = journal(for: line), let me else { return [] }
        do {
            let visits = try await journal.visits()
            let places = Dictionary(try await journal.places().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let byRemote = Dictionary(visits.map { (SocialPaths.remoteID(for: $0.id), $0) }, uniquingKeysWith: { first, _ in first })
            func spot(_ visit: Visit?) -> SharedSpot? { visit?.placeID.flatMap { places[$0] }.map(SharedSpot.init) }

            var shares: [OwnShare] = []
            var listed: Set<SharedVisit.ID> = []
            for item in try await line.store.friendPage(me.session.userID)?.visits ?? [] {
                listed.insert(item.id)
                let visit = byRemote[item.id]
                var state = sharing(of: item)
                if let visit, let held = Self.held(try await line.store.shareStatus(of: visit.id), hasEarlier: true) { state = held }
                shares.append(OwnShare(
                    id: item.id, moment: visit?.moment ?? item.moment, spot: spot(visit) ?? SharedSpot(item), visit: visit,
                    visitedAt: item.visit.visitedAt, note: item.visit.note ?? "", sharing: state,
                    isClose: visit.map { $0.audience == .closeFriends } ?? (item.visit.audience == .close)
                ))
            }
            for visit in visits {
                let id = SocialPaths.remoteID(for: visit.id)
                guard !listed.contains(id), let spot = spot(visit) else { continue }
                let status = try await line.store.shareStatus(of: visit.id)
                let isSending = status == .waiting || (status == .shared && isSettling)
                // Being taken back, there is nothing left of it to show.
                guard status != .removing, let state = isSending ? Sharing.sending : Self.held(status, hasEarlier: false) else { continue }
                shares.append(OwnShare(
                    id: id, moment: visit.moment, spot: spot, visit: visit, visitedAt: visit.startedAt, note: visit.note, sharing: state,
                    isClose: visit.audience == .closeFriends
                ))
            }
            return shares.sorted { ($1.visitedAt, $0.id.rawValue) < ($0.visitedAt, $1.id.rawValue) }
        } catch {
            return []
        }
    }

    /// Sends a visit the server refused once more, as it is.
    func retry(_ visit: Visit.ID) async {
        guard let line, await attempt([:], { try await $0.retry(visit) }) else { return }
        // It shows as on its way before it is.
        await reload()
        await inTurn {
            guard let sent = try? await line.sync.push(now: self.clock), sent.confirmed > 0 else { return }
            self.settle()
            _ = try? await line.sync.pull(now: self.clock)
        }
        await reload()
    }

    /// Takes one back: "Only me" in the journal, or straight from the server
    /// for a visit this iPhone's journal doesn't have.
    func stopSharing(_ share: OwnShare) async {
        guard let line else { return }
        do {
            if let visit = share.visit, let journal = journal(for: line) {
                try await journal.setAudience(.onlyMe, for: visit.id)
                app?.journalChanged()
            } else {
                try await line.sync.withdraw(share.id, now: clock)
                await refresh()
            }
        } catch {
            tell(error)
        }
    }

    // MARK: - What went wrong

    /// One change to who is whose friend, then the screens catch up.
    private func change(_ words: [SocialError: String] = [:], _ work: (SocialSync) async throws -> Void) async -> Bool {
        let isDone = await attempt(words, work)
        await reload()
        return isDone
    }

    func attempt(_ words: [SocialError: String] = [:], _ work: (SocialSync) async throws -> Void) async -> Bool {
        guard let line else { return false }
        do {
            try await work(line.sync)
            return true
        } catch {
            tell(error, words)
            return false
        }
    }

    /// Says it plainly, once. Closing Apple's sheet is not a failure.
    func tell(_ error: any Error, _ words: [SocialError: String] = [:]) {
        if error is CancellationError { return }
        let problem = error as? SocialError
        app?.problem = problem.flatMap { words[$0] } ?? (error as? any LocalizedError)?.errorDescription ?? "Daijin couldn’t do that. Try again."
        if problem == .signedOut { Task { await inTurn { await self.recognise() } } }
    }
}

extension SocialProfile {
    /// "Asha", for a sentence.
    var firstName: String { displayName.split(separator: " ").first.map(String.init) ?? displayName }
}
