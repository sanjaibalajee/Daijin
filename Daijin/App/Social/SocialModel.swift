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
        case agreement, name, earlier
    }

    /// A sign-in under way. While there is one, its screens are in front.
    struct Setup: Equatable {
        var first: Step
        /// Signed in all along: the list of what is shared grew, and it is the only step.
        var isAgain = false
    }

    private(set) var phase = Phase.opening
    private(set) var setup: Setup?
    private(set) var isSigningIn = false
    /// The session is being ended, which takes a few seconds on a bad network.
    private(set) var isLeaving = false
    private(set) var isDeletingAccount = false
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
    /// Asked just now. They show as asked before the server has answered.
    private(set) var asking: Set<SocialProfile.ID> = []
    /// The server takes no second request to them this week.
    private(set) var askedRecently: Set<SocialProfile.ID> = []
    /// Somebody became a friend just now. Friends greets them, once.
    private(set) var newFriend: SocialProfile?
    /// Whom the question is about whether to hear of friends. It is asked once,
    /// when there is somebody to hear of.
    private(set) var noticesQuestion: SocialProfile?
    private(set) var blocked: [BlockedProfile] = []
    /// Friends whose visits stay on their own page.
    private(set) var muted: Set<SocialProfile.ID> = []
    /// People the user reported, of whom nothing shows, the last one first.
    private(set) var hidden: [HiddenPerson] = []
    /// Friends on the user's own list. None of them knows.
    private(set) var closeFriends: Set<SocialProfile.ID> = []
    /// Paws, wants, new friends, and what they did with plans, notes and replies, newest first.
    private(set) var activity: [SocialActivity] = []
    /// Friends' visits that came since the feed was last looked at, oldest
    /// first: the ones the badge counts. One sent late may be from long ago.
    private(set) var newVisits: [FeedItem] = []
    /// What came since the user last looked, by kind.
    private(set) var news = SocialBadge()
    /// The session ended by itself, and the page says so once.
    private(set) var wasSignedOut = false
    /// The user signed out or deleted the account just now.
    private(set) var hasLeft = false
    /// The account is gone and Apple wasn't told, so Daijin is still listed under
    /// Sign in with Apple. Only the user can take it off there.
    private(set) var staysAtApple = false
    /// The user said "Later" to the list that grew. Asked again after the next start.
    private(set) var putsOffAgreement = false
    /// The account page was asked for from another tab. Friends shows it and clears this.
    var wantsAccount = false
    /// Something another part of the app wants shown. Friends shows it and clears this.
    var asked: FriendsAsk?
    /// A friend's visit the widget wants shown. The feed takes it and clears it.
    var visitToShow: SharedVisit.ID?
    /// Someone whose code was opened, until their page has been shown.
    private(set) var invited: String?
    /// Counts the codes that were opened, so the same one opens a second time.
    private(set) var inviteTurn = 0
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
    /// The journal said something that is written down and not sent yet.
    @ObservationIgnored private var hasNoted = false
    /// When the server was last asked for news.
    @ObservationIgnored private var lastRound = Date.distantPast
    @ObservationIgnored private let connection = ConnectionWatch()
    @ObservationIgnored private var isReconnecting = false
    /// Where each of the user's visits stood at the last read.
    @ObservationIgnored private var shareStatuses: [Visit.ID: ShareStatus] = [:]
    /// Pictures asked for in this moment, for one question about all of them.
    @ObservationIgnored private var wantedPictures: Set<String> = []
    @ObservationIgnored private var preparing: Task<Void, Never>?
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
    @ObservationIgnored private var sampleTakenBack: Set<String> = []
    private static let wantsKey = "social.wantedPlaces"
    private static let pawsKey = "social.pawsSeen"
    private static let invitedKey = "social.invited"
    private static let noticesAskedKey = "social.noticesAsked"
    private static let takenBackKey = "social.takenBack"
    /// Whose answers are kept here, for when somebody else signs in.
    private static let lastUserKey = "social.lastUser"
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

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        notices.readAgain()
        keeper.readAgain()
        if invited == nil { invited = defaults.string(forKey: Self.invitedKey) }
    }

    func attach(to app: AppModel) {
        self.app = app
        pushes.social = self
        // iOS keeps one request for the whole app, and mail may still want it.
        notices.askForMail = { [weak app] in app?.gmail.schedule() }
        // A friend's picture is named by its path on the server.
        app.moments.elsewhere = { [weak self] path in await self?.picture(at: path) }
        app.companionsInYear = { [weak self] in await self?.companions(during: $0) ?? [] }
        if hasServer { connection.begin { [weak self] in self?.reconnected() } }
        #if DEBUG
        FriendsDebug.begin(app)
        #endif
    }

    /// What the tab shows as its number: requests, new visits, and what friends did.
    var badge: Int { phase == .ready ? news.total : 0 }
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
        asking = []
        askedRecently = []
        newFriend = nil
        noticesQuestion = nil
        shareStatuses = [:]
        blocked = []
        muted = []
        hidden = []
        closeFriends = []
        activity = []
        newVisits = []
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
        // The sample person hasn’t looked for a few days. Said before anything is
        // there, as looking at Activity means having seen all that is in it.
        try await vault.demo.markActivitySeen(now: now - 36 * 3600)
        try await sync.pull(now: now)
        try await vault.demo.markFeedSeen(now: now - 4 * 86_400)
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
        staysAtApple = false
        putsOffAgreement = false
        // The next to sign in may be someone else: they say their own age and agree themselves.
        if line?.kind == .personal {
            for key in [Self.adultKey, Self.consentKey] { defaults.removeObject(forKey: key) }
            // Nobody gets them now. Signed in again, they are made again.
            photos(for: .personal).copies.removeAll(except: [String]())
            keeper.forgetReminders()
            pushes.stop()
        }
        if line?.kind == .demo {
            sampleAnswers = [:]
            sampleTakenBack = []
        }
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

    /// The iPhone has a connection. Whatever waited for one goes now.
    private func reconnected() {
        guard !isReconnecting, line?.kind != .demo else { return }
        guard phase == .unreachable || phase == .ready && (isOffline || (me?.waitingCount ?? 0) > 0) else { return }
        isReconnecting = true
        Task {
            await refresh()
            isReconnecting = false
        }
    }

    /// Reads what is new and sends what waits. Pulling down asks for it, and
    /// then a failure from before isn't waited out.
    func refresh(force: Bool = true) async { await refresh(force: force, isLook: false) }

    /// Looks whether there is anything new, unless that was done within `seconds`.
    /// Nothing on screen is read again when there isn't. The sample has no one to wait for.
    func look(after seconds: TimeInterval) async {
        guard phase == .ready, line?.kind == .personal, Date.now.timeIntervalSince(lastRound) >= seconds else { return }
        await refresh(force: false, isLook: true)
    }

    private func refresh(force: Bool, isLook: Bool) async {
        await inTurn {
            if self.phase == .unreachable {
                // Without a line the files couldn't even be opened, such as on a locked iPhone.
                if self.line == nil, let kind = self.app?.ledger { return await self.open(kind) }
                await self.recognise()
            }
            if self.phase == .ready { await self.round(force: force, isLook: isLook) }
        }
    }

    private func round(force: Bool = false, isLook: Bool = false) async {
        guard let line, let journal = journal(for: line) else { return }
        let turn = turn, wasOffline = isOffline
        lastRound = .now
        do {
            var isStopped = false
            switch line.kind {
            case .demo:
                let pushed = try await line.sync.push(now: clock, force: force)
                try await line.sync.pull(now: clock)
                if self.turn == turn { tellRefused(pushed) }
                _ = try? await line.sync.openNotes(in: journal, now: clock)
            case .personal:
                let (pulled, pushed) = try await exchange(on: line, journal, force: force)
                if pushed.stoppedBy == .signedOut { throw SocialError.signedOut }
                // A wait from before says nothing about the connection there is now.
                isStopped = pulled == nil || pushed.isOffline
                // The answer to what was sent, with the time friends will see it.
                if pushed.confirmed > 0, !isStopped {
                    settle()
                    try await line.sync.pull(now: clock)
                } else if pulled != nil {
                    isSettling = false
                }
                if self.turn == turn { tellRefused(pushed) }
                if !isStopped { _ = try? await line.sync.openNotes(in: journal, now: clock) }
                await removeCopies(of: journal)
            }
            guard self.turn == turn else { return }
            if isOffline != isStopped { isOffline = isStopped }
        } catch SocialError.signedOut {
            guard self.turn == turn else { return }
            await recognise()
            return
        } catch SocialError.offline {
            if self.turn == turn, !isOffline { isOffline = true }
        } catch {
            // Tried again with the next round.
        }
        // Back online, pictures that are missing are asked for again.
        await reload(isLook: isLook && !(wasOffline && !isOffline))
    }

    /// `SocialSync.refresh` in its steps, so that what another phone took back is
    /// known by name. Offline there is no read, and the outbox has its own backoff.
    private func exchange(
        on line: Line, _ journal: JournalStore, force: Bool
    ) async throws -> (pull: SocialSync.PullOutcome?, push: SocialSync.PushOutcome) {
        var pulled: SocialSync.PullOutcome?
        do { pulled = try await line.sync.pull(now: clock) } catch SocialError.offline {}
        // Before the journal is looked at, or a visit taken back would go up again.
        await takeElsewhere(on: line)
        let noted = try await line.sync.lookThrough(journal, holding: { await self.held }, now: clock)
        await keep(noted.changed, in: journal, on: line)
        let pushed = try await line.sync.push(now: clock, force: force)
        // The newer choice was made on another phone. It counts here too, and this one isn't sent again.
        if pushed.changedElsewhere > 0 { await takeElsewhere(on: line) }
        return (pulled, pushed)
    }

    /// Brings into the journal what another phone decided about the user's
    /// visits, and keeps in mind which of them it took back.
    private func takeElsewhere(on line: Line) async {
        guard let journal = journal(for: line), let changed = try? await line.sync.takeWithdrawals(in: journal, now: clock) else { return }
        await keep(changed, in: journal, on: line)
    }

    private func keep(_ changed: [Visit.ID], in journal: JournalStore, on line: Line) async {
        guard !changed.isEmpty else { return }
        var back = Set(defaults.stringArray(forKey: Self.takenBackKey) ?? [])
        for id in changed {
            let visit = try? await journal.visit(id)
            if visit?.audience == .onlyMe { back.insert(id.rawValue) }
        }
        // Straight into the user's own list: the sample has no other phone, and may be on screen by now.
        defaults.set(back.sorted(), forKey: Self.takenBackKey)
        // The switch here says so from now on.
        if self.line?.kind == line.kind { app?.journalChanged() }
    }

    /// Visits that are "Only me" because another iPhone said so.
    private var takenBack: Set<String> {
        get { isSample ? sampleTakenBack : Set(defaults.stringArray(forKey: Self.takenBackKey) ?? []) }
        set { if isSample { sampleTakenBack = newValue } else { defaults.set(newValue.sorted(), forKey: Self.takenBackKey) } }
    }

    /// Shared again, a visit is no longer taken back. Nor is one that is gone.
    private func forgetSharedAgain(in journal: JournalStore) async {
        guard !takenBack.isEmpty, let visits = try? await journal.visits() else { return }
        let left = takenBack.intersection(visits.filter { $0.audience == .onlyMe }.map(\.id.rawValue))
        if left != takenBack { takenBack = left }
    }

    #if DEBUG
    /// As if another iPhone had taken this one back.
    func pretendTakenBack(_ id: Visit.ID) async {
        guard let app else { return }
        await app.setAudience(.onlyMe, for: id)
        takenBack.insert(id.rawValue)
    }
    #endif

    /// Something in the journal changed. Several changes in a row are looked at once.
    func journalChanged() {
        guard phase == .ready else { return }
        noting?.cancel()
        noting = Task {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            await noteJournal()
            guard !Task.isCancelled else { return }
            await inTurn { await self.takeInJournal() }
        }
    }

    /// The app is leaving the screen. What the journal just said, such as
    /// "Only me", still gets to the server first, if iOS allows the moment.
    func finishBeforeLeaving() async {
        await noting?.value
        // And whatever is on its way already.
        if line?.kind == .personal, (me?.waitingCount ?? 0) > 0 { await last?.value }
    }

    /// Writes down what the journal says now, without waiting for photos that
    /// are being sent: a visit taken back must not go up meanwhile.
    private func noteJournal() async {
        guard phase == .ready, let line, line.kind == .personal, let journal = journal(for: line) else { return }
        await takeElsewhere(on: line)
        guard let noted = try? await line.sync.lookThrough(journal, holding: { await self.held }, now: clock) else { return }
        await keep(noted.changed, in: journal, on: line)
        guard noted.queued > 0 else { return }
        hasNoted = true
        // It shows as on its way before it is.
        await reload()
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
        await forgetSharedAgain(in: journal)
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
                await noteJournal()
                // Before anything is sent, so they go without a connection too.
                await removeCopies(of: journal)
                if hasNoted {
                    hasNoted = false
                    let pushed = try await line.sync.push(now: clock)
                    tellRefused(pushed)
                    if pushed.confirmed > 0 {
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
    ///
    /// - Parameter isLook: Nobody did anything, so `revision` only counts when something is different.
    func reload(isLook: Bool = false) async {
        guard let line, phase == .ready else { return }
        let turn = turn, limit = feedLimit, calendar = app?.calendar ?? .autoupdatingCurrent
        // Every read may bring word of a visit taken back on another phone.
        await takeElsewhere(on: line)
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
            let news = try await line.store.badge(activity: activity)
            let newVisits: [FeedItem] = try await line.store.newVisits().reversed()
            let statuses = try await line.store.shareStatuses()
            let places = try await journal(for: line)?.places() ?? []
            let ownVisits = try await line.store.journalVisits()
            let together = try await readTogether(line)
            let (tables, moments) = try await arrange(weeks, on: line)
            guard self.turn == turn, phase == .ready else { return }
            let known = Set(self.friends.map(\.id))
            let answered = friends.first { friend in !known.contains(friend.id) && self.outgoing.contains { $0.id == friend.id } }
            var isDifferent = false
            // What is the same isn't written again, so nothing draws for it.
            func take<Value: Equatable>(_ value: Value, as path: ReferenceWritableKeyPath<SocialModel, Value>) {
                guard self[keyPath: path] != value else { return }
                self[keyPath: path] = value
                isDifferent = true
            }
            take(me, as: \.me)
            take(weeks, as: \.weeks)
            take(tables, as: \.tables)
            take(moments, as: \.ownMoments)
            take(friends, as: \.friends)
            take(requests.incoming, as: \.incoming)
            take(requests.outgoing, as: \.outgoing)
            take(blocked, as: \.blocked)
            take(muted, as: \.muted)
            take(hidden, as: \.hidden)
            take(close, as: \.closeFriends)
            take(activity, as: \.activity)
            take(news, as: \.news)
            take(newVisits, as: \.newVisits)
            take(together, as: \.together)
            take(places, as: \.ownPlaces)
            take(ownVisits, as: \.ownVisits)
            take(statuses, as: \.shareStatuses)
            take(weeks.reduce(0) { $0 + $1.items.count } >= limit, as: \.hasEarlier)
            // They said yes to being asked.
            if let answered { newFriend = answered }
            guard !isLook || isDifferent else { return }
            revision += 1
            if line.kind == .personal {
                if let user = me?.session.userID.rawValue, defaults.string(forKey: Self.lastUserKey) != user { defaults.set(user, forKey: Self.lastUserKey) }
                app?.widget.changed()
                // An empty list before the first read is no word about anybody.
                if me?.hasRead == true { notices.keepBells(of: friends) }
                notices.hasWaiting = (me?.waitingCount ?? 0) > 0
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
        staysAtApple = false
        defer { isSigningIn = false }
        let turn = turn
        do {
            let credential = if line.backend is ScriptedSocial { SampleFriends.credential } else { try await SystemQuestion.during { try await AppleSignIn.credential() } }
            // Another ledger is on screen by now, or everything was erased.
            guard self.turn == turn else { return }
            var result: Result<SocialSession, any Error>?
            // In turn, so erasing or signing out never crosses it.
            await inTurn {
                do {
                    // Earlier visits stay private until the question about them is answered.
                    let session = try await line.sync.signIn(with: credential, sharingEarlierVisits: line.kind == .demo, now: self.clock)
                    if line.kind == .personal {
                        // Bells, notices and paws of whoever was here before are not theirs.
                        let user = session.userID.rawValue
                        if let last = self.defaults.string(forKey: Self.lastUserKey), last != user { self.forgetAnswers(of: line, keepsInvitation: true) }
                        self.defaults.set(user, forKey: Self.lastUserKey)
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
        guard (try? await line.store.session())?.hasProfile == true else { return setup = Setup(first: .agreement) }
        // Back again with an empty journal: there is nothing to ask about.
        if await hasEarlierVisits() { setup = Setup(first: .earlier) } else { await finishSetup(sharingEarlier: false) }
    }

    /// Whether the journal has a visit that friends would see if earlier ones are shared.
    private func hasEarlierVisits() async -> Bool {
        guard let line, let journal = journal(for: line) else { return false }
        let places = Dictionary(((try? await journal.places()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ((try? await journal.visits()) ?? []).contains { visit in
            SharePolicy.shares(visit, at: visit.placeID.flatMap { places[$0] }, sharingSince: nil, now: .now)
        }
    }

    /// The user is 18 or older and agrees to what friends see.
    func agree() {
        note(.now, for: Self.adultKey)
        note(.now, for: Self.consentKey)
    }

    /// More is shared than the user once agreed to, and it is time to ask. Until
    /// they answer, everything goes on as before.
    var asksAgreement: Bool {
        guard phase == .ready, setup == nil, !isSuspended, !putsOffAgreement, let me else { return false }
        #if DEBUG
        if FriendsDebug.screen == "agreementAgain" { return true }
        #endif
        return me.needsAgreement
    }

    func askAgreement() { setup = Setup(first: .agreement, isAgain: true) }

    /// Yes to the list as it is now. `false` when the server couldn't be told, which was said.
    func agreeAgain() async -> Bool {
        guard await attempt([:], { try await $0.agree() }) else { return false }
        await reload()
        putOffAgreement()
        return true
    }

    /// "Later" takes nothing away. The question comes back after the next start.
    func putOffAgreement() {
        putsOffAgreement = true
        setup = nil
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
        guard let line, let me, let journal = journal(for: line), let visits = try? await journal.visits() else { return 0 }
        let joined = joinedAt, statuses = (try? await line.store.shareStatuses()) ?? [:]
        let shared = Set((try? await line.store.friendPage(me.session.userID))?.visits.map(\.id) ?? [])
        return visits.count { visit in
            guard visit.startedAt < joined, !visit.isAudienceChosen else { return false }
            return statuses[visit.id] == .waiting || shared.contains(SocialPaths.remoteID(for: visit.id))
        }
    }

    /// A visit from before joining that friends don't see, and could.
    struct EarlierVisit: Identifiable, Equatable {
        var visit: Visit
        var place: Place

        var id: Visit.ID { visit.id }
    }

    /// Newest first. Empty until somebody is signed in.
    func earlierVisits() async -> [EarlierVisit] {
        guard phase == .ready, let line, let journal = journal(for: line), let visits = try? await line.sync.earlierVisits(in: journal, now: clock),
              let places = try? await journal.places() else { return [] }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return visits.compactMap { visit in visit.placeID.flatMap { byID[$0] }.map { EarlierVisit(visit: visit, place: $0) } }
    }

    /// Shares the ones the user picked, each with whom it would go to from today.
    func shareEarlier(_ picked: [EarlierVisit]) async -> Bool {
        guard let line, let journal = journal(for: line) else { return false }
        defer { app?.journalChanged() }
        do {
            for one in picked { try await journal.setAudience(SharePolicy.audience(of: one.visit, at: one.place), for: one.id) }
            return true
        } catch {
            tell(error)
            return false
        }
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
        guard let line, !isLeaving else { return }
        isLeaving = true
        defer { isLeaving = false }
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
    /// the server can't be reached, because then nothing was removed. Where
    /// Apple wasn't told, the last page says what is left to do.
    @discardableResult
    func deleteAccount() async -> Bool {
        guard let line, !isDeletingAccount else { return false }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        // Until the server says otherwise.
        var apple = AppleOutcome.unknown
        do {
            do {
                apple = try await line.sync.deleteAccount()
            } catch SocialError.halfDeleted {
                // It goes on where it stopped, and most of what stops it is over a moment later.
                try? await Task.sleep(for: .seconds(2))
                apple = try await line.sync.deleteAccount()
            }
        } catch SocialError.offline {
            // The server may have done it, and only its answer got lost.
            switch await isAccountThere(on: line) {
            case true?:
                app?.problem = "Daijin couldn’t reach the server, so your account is still there. Try again."
                return false
            case nil:
                app?.problem = "Daijin didn’t hear back from the server. Try again to be sure your account is deleted."
                return false
            case false?:
                try? await line.sync.signOut(now: clock)
            }
        } catch {
            tell(error)
            return false
        }
        forgetAnswers(of: line)
        if self.line?.kind == line.kind {
            signedOut()
            hasLeft = true
            staysAtApple = apple.needsUser
        }
        return true
    }

    /// Whether the user's profile is still on the server. `nil` when that can't be told.
    private func isAccountThere(on line: Line) async -> Bool? {
        // A stopped account may change nothing, which would look the same as gone.
        guard let me, !me.isSuspended else { return nil }
        do {
            // Says again what is so already. Without a profile there is nothing to say it to.
            try await line.backend.setFindable(me.isFindable)
            return true
        } catch SocialError.refused, SocialError.notFound {
            return false
        } catch {
            return nil
        }
    }

    /// - Parameter keepsInvitation: A code was opened to be there after signing in.
    private func forgetAnswers(of line: Line, keepsInvitation: Bool = false) {
        guard line.kind == .personal else { return }
        for key in [Self.askEarlierKey, Self.joinedKey, Self.adultKey, Self.consentKey, Self.wantsKey, Self.pawsKey, Self.noticesAskedKey, Self.lastUserKey, Self.takenBackKey] {
            defaults.removeObject(forKey: key)
        }
        if !keepsInvitation { forgetInvited() }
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
        // Also where nobody ever signed in, or the next person here would be asked about them.
        forgetInvited()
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
        sampleTakenBack = []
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
        return asking.contains(id) || outgoing.contains { $0.id == id } ? .askedByMe : .stranger
    }

    /// Asks somebody to be friends. It shows at once, and is taken back when the server says no.
    @discardableResult
    func ask(_ person: SocialProfile) async -> Bool {
        guard let line, !asking.contains(person.id) else { return false }
        let turn = turn
        asking.insert(person.id)
        defer { asking.remove(person.id) }
        do {
            let status = try await line.sync.requestFriend(person.id, now: clock)
            await reload()
            guard self.turn == turn else { return true }
            // They had asked as well.
            if status == .accepted { welcome(person.id) } else { offerNotices(about: person) }
            return true
        } catch SocialError.askedRecently {
            askedRecently.insert(person.id)
            app?.problem = "You asked \(person.firstName) this week already. They can add you: show them your code."
        } catch {
            tell(error, [
                .refused: "You can’t ask them right now. Try again in a few days.", .notFound: "They’re no longer on Daijin.",
                .tooMany: "You asked many people today. Try again tomorrow.",
            ])
        }
        await reload()
        return false
    }

    @discardableResult
    func accept(_ id: SocialProfile.ID) async -> Bool {
        let isDone = await change([.notFound: "They took their request back."]) { try await $0.acceptFriend(id, now: self.clock) }
        if isDone { welcome(id) }
        return isDone
    }

    /// Their visits come with a read after this one.
    private func welcome(_ id: SocialProfile.ID) {
        settle()
        guard let friend = friends.first(where: { $0.id == id }) else { return }
        newFriend = friend
        offerNotices(about: friend)
    }

    /// The page about a new friend was closed.
    func didWelcome() { newFriend = nil }

    // MARK: - Whether to hear of friends

    private func offerNotices(about person: SocialProfile) {
        guard line?.kind == .personal, !notices.isOn, !defaults.bool(forKey: Self.noticesAskedKey) else { return }
        noticesQuestion = person
    }

    func answerNotices(_ isWanted: Bool) async {
        noticesQuestion = nil
        defaults.set(true, forKey: Self.noticesAskedKey)
        guard isWanted else { return }
        await SystemQuestion.during { await notices.set(true) }
        await app?.permission.check()
        guard !notices.isBlocked else {
            app?.problem = "Notifications are off for Daijin. Turn them on in the Settings app, then try again."
            return
        }
        await pushes.follow()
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
        guard await attempt([.notFound: "That visit is no longer there."], { try await $0.setPaw(isOn, on: id, now: self.clock) }) else { return false }
        await reload()
        return await isTaken(.paw, on: id)
    }

    /// Sends what waits. `false` when the server wouldn't take this one, which was said.
    private func isTaken(_ kind: Reaction.Kind, on id: SharedVisit.ID) async -> Bool {
        var refused: [ReactionChange] = []
        await inTurn { refused = await self.sendWaiting()?.refusedReactions ?? [] }
        return !refused.contains { $0.visitID == id && $0.kind == kind }
    }

    /// Sends what waits, and says what the server wouldn't take. In turn only.
    @discardableResult
    func sendWaiting() async -> SocialSync.PushOutcome? {
        guard let line, let outcome = try? await line.sync.push(now: clock) else { return nil }
        guard self.line?.kind == line.kind else { return outcome }
        tellRefused(outcome)
        // What was refused no longer shows, or shows as not sent.
        if !(outcome.dropped.isEmpty && outcome.refusedReplies.isEmpty && outcome.refusedLines.isEmpty && outcome.refusedReactions.isEmpty)
            || outcome.changedElsewhere > 0 { await reload() }
        return outcome
    }

    /// Says "I want to go there too": the friend hears of it, and the place is
    /// on the user's own list. Taken back, both are gone. `false` when it
    /// could not be said.
    @discardableResult
    func setWant(_ isOn: Bool, on item: FeedItem) async -> Bool {
        guard let line, let app else { return false }
        let spot = SharedSpot(item)
        var place = keepable(spot)
        if isOn, place == nil {
            await lookUp(spot.appleID)
            place = keepable(spot)
        }
        guard self.line?.kind == line.kind else { return false }
        // The friend isn't told of a place the user then doesn't have.
        if isOn, place == nil {
            app.problem = "Daijin doesn’t know that place yet. Try again when you’re online."
            return false
        }
        guard await attempt([.notFound: "That visit is no longer there."], { try await $0.setWant(isOn, on: item.id, now: self.clock) }) else { return false }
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
        return await isTaken(.want, on: item.id)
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
        guard let newest = (weeks.flatMap(\.items) + newVisits).map(\.visit.visibleAt).max() else { return }
        await markSeen(upTo: newest)
    }

    /// Visits that friends could see by `moment` were looked at. By the
    /// server's time and not the phone's, or one still on its way would never
    /// count as new. What is on screen stays as it is.
    func markSeen(upTo moment: Date) async {
        guard let line, news.newVisitCount > 0 else { return }
        try? await line.store.markFeedSeen(now: moment)
        guard let left = try? await line.store.newVisits(), self.line?.kind == line.kind else { return }
        newVisits = left.reversed()
        news.newVisitCount = left.count
    }

    func markActivitySeen() async {
        guard let line, news.newActivityCount > 0 else { return }
        try? await line.store.markActivitySeen(now: clock)
        if self.line?.kind == line.kind { news.newActivityCount = 0 }
    }

    /// The journal's visit behind one that friends see.
    func ownVisit(_ id: SharedVisit.ID) async -> Visit.ID? {
        if let known = ownVisits[id] { return known }
        guard let line, let journal = journal(for: line) else { return nil }
        // Shared from another iPhone, whose backup this journal came from.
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
        // Behind an open sheet nobody would see that the link did anything.
        FrontScreen.clear()
        invited = invite.handle
        inviteTurn += 1
        defaults.set(invite.handle, forKey: Self.invitedKey)
        // The sample's friends are made up. A real one waits for the user's own.
        if app?.isDemo == true {
            app?.problem = "This is the sample. @\(invite.handle) is waiting for you once you start your own map."
        } else {
            app?.tab = .friends
        }
    }

    /// The person behind the code. One who can be added, or who asked, stays
    /// invited until the user has answered (`forgetInvited`), however often
    /// Friends is opened meanwhile. Everybody else is opened once.
    func openInvited() async -> SocialProfile? {
        guard line?.kind == .personal, phase == .ready, setup == nil, !isSuspended, let handle = invited else { return nil }
        do {
            guard let line else { return nil }
            // Also someone who isn't found by searching: the code is from them.
            let person = try await line.sync.invitedProfile(handle: handle)
            // Another code was opened meanwhile, and has a turn of its own.
            guard invited == handle else { return nil }
            if person.map({ isToAnswer($0.id) }) != true { forgetInvited() }
            if person == nil, handle != self.handle { app?.problem = "Nobody is called @\(handle) on Daijin." }
            return person
        } catch {
            if error is CancellationError { return nil }
            // Kept until there is a connection. The page already says there is none.
            if !(isOffline && error as? SocialError == .offline) { tell(error) }
            return nil
        }
    }

    /// Whether an invitation from them is a question. With a friend, somebody who
    /// was asked already or who is blocked, their page says how things stand.
    func isToAnswer(_ id: SocialProfile.ID) -> Bool {
        switch tie(with: id) {
        case .askedMe: true
        case .stranger: !askedRecently.contains(id) && !isHidden(id) && !blocked.contains { $0.id == id }
        case .friend, .askedByMe: false
        }
    }

    func forgetInvited() {
        invited = nil
        defaults.removeObject(forKey: Self.invitedKey)
    }

    // MARK: - In the background

    /// iOS lent the app a moment. Sends what waits and reads what is new, and says so if asked to.
    func refreshInBackground() async {
        guard notices.isListening || notices.hasWaiting, hasServer, let app, app.ledger == .personal else { return }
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
        let folder = photos(for: line.kind)
        guard !FileManager.default.fileExists(atPath: folder.file(for: path).path(percentEncoded: false)) else {
            return (try? await line.sync.photo(at: path)).map { .init(url: $0) }
        }
        // Away from Wi-Fi the thumbnail stands in.
        let small = app?.preferences.prefersSmallPhotos == true ? SocialPaths.thumb(ofPhoto: path) : nil
        if line.kind == .personal { await prepare(small ?? path, on: line) }
        return (try? await line.sync.photo(at: small ?? path)).map { .init(url: $0, isStandIn: small != nil) }
    }

    /// A page asks for all its pictures in one moment. The server then hears of them once and not one by one.
    private func prepare(_ path: String, on line: Line) async {
        wantedPictures.insert(path)
        let task = preparing ?? Task {
            try? await Task.sleep(for: .milliseconds(40))
            let paths = wantedPictures.sorted()
            wantedPictures = []
            preparing = nil
            await line.sync.preparePhotos(at: paths)
        }
        preparing = task
        await task.value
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
        /// Being taken back, before anybody could see it.
        case removing
        /// The user chose fewer people, and those from before see it until the server is told.
        case stillSeen
        /// "Only me" since another iPhone of the user's said so.
        case takenBack
    }

    /// One of the user's own visits, and who that is about.
    struct Standing: Equatable {
        var sharing: Sharing
        /// Only close friends see it, by the server's last word. What was chosen
        /// here may not have got there yet.
        var isClose = false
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

    func sharing(of visit: Visit) async -> Standing {
        guard phase == .ready, let line, let journal = journal(for: line), let me else { return Standing(sharing: .off) }
        let place: Place? = if let id = visit.placeID { try? await journal.place(id) } else { nil }
        let state = try? await line.store.shareState(of: visit.id)
        let remote = SocialPaths.remoteID(for: visit.id)
        let known = (try? await line.store.friendPage(me.session.userID))?.visits.first { $0.id == remote }
        return standing(
            state, chosen: SharePolicy.audience(of: visit, at: place), known: known, visitedAt: visit.startedAt,
            isTakenBack: takenBack.contains(visit.id.rawValue)
        )
    }

    /// - Parameters:
    ///   - state: What the server last said, and what is on its way there. The
    ///     sample's visits have none, and `known` says it.
    ///   - chosen: Whom the journal has it for, which may not even be written down for sending yet.
    ///   - known: The visit as friends have it.
    private func standing(_ state: ShareState?, chosen: Visit.Audience, known: FeedItem?, visitedAt: Date, isTakenBack: Bool = false) -> Standing {
        let status = state?.status ?? .shared
        let shown: Visit.Audience? = known.map { $0.visit.audience == .close ? .closeFriends : .friends }
        let seenBy = state?.confirmed ?? shown ?? .onlyMe
        let isClose = (seenBy == .onlyMe ? chosen : seenBy) == .closeFriends
        func stands(_ sharing: Sharing) -> Standing { Standing(sharing: sharing, isClose: isClose) }
        if chosen != .onlyMe, let held = Self.held(status, hasEarlier: known != nil) { return stands(held) }
        // Not where nothing is on its way: then another iPhone shared it again, and friends see it.
        if Self.isFewer(chosen, than: seenBy), status != .notShared {
            // Before its two hours are over there is nobody to say this of.
            let from = state?.visibleAt ?? known?.visit.visibleAt ?? visitedAt + ScriptedSocial.visibilityDelay
            return stands(from <= clock ? .stillSeen : chosen == .onlyMe ? .removing : .sending)
        }
        if chosen == .onlyMe, seenBy == .onlyMe { return stands(isTakenBack ? .takenBack : .onlyYou) }
        if let known { return stands(sharing(of: known)) }
        return stands(status == .waiting || (status == .shared && isSettling) ? .sending : .notShared)
    }

    private static func isFewer(_ one: Visit.Audience, than other: Visit.Audience) -> Bool {
        switch (one, other) {
        case (.onlyMe, .closeFriends), (.onlyMe, .friends), (.closeFriends, .friends): true
        default: false
        }
    }

    /// Why friends don't see a visit as it is now, if something keeps it from them.
    private static func held(_ status: ShareStatus, hasEarlier: Bool) -> Sharing? {
        switch status {
        case .refused: .refused(hasEarlier: hasEarlier)
        case .hidden: .hidden
        case .suspended: .suspended
        case .notShared, .waiting, .shared, .removing: nil
        }
    }

    private func sharing(of item: FeedItem) -> Sharing {
        if isSuspended { return .suspended }
        guard item.visit.visibleAt <= clock else { return .waiting(until: item.visit.visibleAt) }
        return .shared(paws: item.visit.reactions.filter { $0.kind == .paw }.compactMap { paw in friends.first { $0.id == paw.userID } })
    }

    /// Everything of the user's that friends see or soon will, newest first. One
    /// taken back stays until they no longer see it.
    func ownShares() async -> [OwnShare] {
        guard phase == .ready, let line, let journal = journal(for: line), let me else { return [] }
        do {
            let visits = try await journal.visits()
            let places = Dictionary(try await journal.places().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let byRemote = Dictionary(visits.map { (SocialPaths.remoteID(for: $0.id), $0) }, uniquingKeysWith: { first, _ in first })
            let states = try await line.store.shareStates()
            func chosen(_ visit: Visit) -> Visit.Audience { SharePolicy.audience(of: visit, at: visit.placeID.flatMap { places[$0] }) }
            func spot(_ visit: Visit?) -> SharedSpot? { visit?.placeID.flatMap { places[$0] }.map(SharedSpot.init) }

            var shares: [OwnShare] = []
            var listed: Set<SharedVisit.ID> = []
            for item in try await line.store.friendPage(me.session.userID)?.visits ?? [] {
                listed.insert(item.id)
                let visit = byRemote[item.id]
                // One the journal doesn't have is known by the server's name for it.
                let state = states[visit?.id ?? Visit.ID(item.id.rawValue.uppercased())]
                let shown: Visit.Audience = item.visit.audience == .close ? .closeFriends : .friends
                let stands = standing(
                    state, chosen: visit.map { chosen($0) } ?? state?.pending ?? state?.confirmed ?? shown, known: item, visitedAt: item.visit.visitedAt
                )
                shares.append(OwnShare(
                    id: item.id, moment: visit?.moment ?? item.moment, spot: spot(visit) ?? SharedSpot(item), visit: visit,
                    visitedAt: item.visit.visitedAt, note: item.visit.note ?? "", sharing: stands.sharing, isClose: stands.isClose
                ))
            }
            for visit in visits {
                let id = SocialPaths.remoteID(for: visit.id)
                guard !listed.contains(id), let spot = spot(visit) else { continue }
                guard let state = states[visit.id] else { continue }
                let stands = standing(state, chosen: chosen(visit), known: nil, visitedAt: visit.startedAt)
                switch stands.sharing {
                case .sending, .stillSeen, .refused, .hidden, .suspended: break
                // Nobody has it, and nobody will.
                case .off, .onlyYou, .notShared, .waiting, .shared, .removing, .takenBack: continue
                }
                shares.append(OwnShare(
                    id: id, moment: visit.moment, spot: spot, visit: visit, visitedAt: visit.startedAt, note: visit.note, sharing: stands.sharing,
                    isClose: stands.isClose
                ))
            }
            return shares.sorted { ($1.visitedAt, $0.id.rawValue) < ($0.visitedAt, $1.id.rawValue) }
        } catch {
            return []
        }
    }

    /// Whether friends see a visit from then as soon as the server has it. They
    /// wait two hours for one that is newer.
    func isSeenAtOnce(_ visitedAt: Date) -> Bool { clock.timeIntervalSince(visitedAt) > ScriptedSocial.oldEnough }

    /// Everything the server has of the user, as a file to keep.
    func exportMe() async throws -> Data {
        guard let line else { throw SocialError.signedOut }
        return try await line.sync.exportMe()
    }

    /// Sends a visit the server refused once more, as it is.
    func retry(_ visit: Visit.ID) async {
        guard let line, await attempt([:], { try await $0.retry(visit) }) else { return }
        // It shows as on its way before it is.
        await reload()
        await inTurn {
            guard let sent = await self.sendWaiting(), sent.confirmed > 0 else { return }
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
