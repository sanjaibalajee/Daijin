import DaijinCore
import Foundation
import Observation
import SwiftUI
import UIKit

/// Holds the open ledger, the journal beside it, and the summaries every screen shares.
///
/// All changes to the ledger go through `perform`, which reloads the summaries
/// afterwards, so Money, Activity and Review always describe the same ledger state.
/// The journal is a second file: nothing reads both in one query, and the sample
/// has its own copy of each.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case opening
        case getStarted
        case ready
        case failed
    }

    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let undo: LedgerUndo?
        let ledger: LedgerKind
        /// Daijin did it by itself, so it stays until the user was on Money to see it.
        var waitsToBeSeen = false
    }

    private(set) var phase = Phase.opening
    /// The first launch begins at the town: the sample was the welcome.
    private(set) var skipsWelcome = false
    private(set) var ledger = LedgerKind.personal
    private(set) var now = Date.now
    private(set) var today: TodaySummary?
    /// The week or month Home shows. Always replaced as a whole, so the figures of
    /// one period never stand under the dates of another.
    private(set) var report: SpendingReport?
    /// How each credit card stands today, whichever period Home shows.
    private(set) var cards: [CardStanding] = []
    private(set) var reviewItems: [ReviewItem] = []
    private(set) var accounts: [Account] = []
    private(set) var categories: [SpendingCategory] = []
    /// Changes whenever the ledger might have. Screens reload when it does.
    private(set) var revision = 0
    private(set) var toast: Toast?
    /// Counts successful changes, to drive haptics.
    private(set) var successes = 0
    /// Counts changes that were not saved, for the other haptic.
    private(set) var failures = 0
    /// Everything is being erased, which can take a few seconds.
    private(set) var isErasing = false
    /// The iPhone's own backup has no payments in it, because some were read
    /// from email. Then only a backup made in Daijin holds them.
    private(set) var leavesPaymentsOut = false
    /// Changes whenever the journal might have. Map and Journal reload when it does.
    private(set) var journalRevision = 0 { didSet { changes += 1; social.journalChanged(); widget.changed(); spotlight.changed() } }
    /// The starter places, read once from the app. Empty until then.
    private(set) var catalogue = SeedCatalogue.empty
    /// The towns of the world, read once from the app. Until then only the launch cities.
    private(set) var atlas = TownAtlas.empty
    /// Where the user lives: the town of the first launch, until they say otherwise. Empty: worked out from their visits.
    var homeTowns = HomeTowns.remembered { didSet { HomeTowns.remembered = homeTowns; journalRevision += 1 } }
    /// A problem to show the user. Never contains amounts or merchant names.
    var problem: String?
    /// Screens that could show `problem`, frontmost last. Managed by `presentsProblems()`.
    var problemPresenters: [UUID] = []

    /// A place another screen wants shown on the map. The map takes it and clears it.
    var placeToShow: Place.ID?
    /// One of the user's visits the widget wants shown. The Journal takes it and clears it.
    var visitToShow: Visit.ID?
    /// Something to look for in the Journal, asked of Siri. The Journal takes it and clears it.
    var searchToShow: String?
    /// A trip the year's recap leads to. The Journal takes it and clears it.
    var tripToShow: Trip.ID?
    /// A town another screen wants the map to stand over. The map takes it and clears it.
    var townToShow: Town?
    /// The place of a visit added just now. Its pin lands on the map, once.
    private(set) var arrival: Arrival?

    struct Arrival: Equatable {
        var place: Place.ID
        /// Tells two visits to the same place apart.
        var count: Int
    }

    /// Friends who were at the same places in a stretch of time, and how often,
    /// for the year's recap. Whoever knows about friends sets it; without it
    /// the recap has no such page.
    @ObservationIgnored var companionsInYear: ((DateInterval) async -> [YearRecap.Companion])?

    /// The tab in front. Kept here so it outlives a change of ledger.
    var tab = MainTabs.Destination.map
    /// What Money has pushed, deepest last. Empty at its first page.
    var moneyPath: [LedgerRoute] = []
    /// The daily pick's reminder was tapped. The map starts the round and clears this.
    var wantsRound = false
    /// The cat was asked for a place from "Want to go". The map shows it and clears this.
    var wantsCatPick = false
    /// The weekly reminder was tapped. Money shows the week and clears this.
    var wantsWeek = false
    /// The same for the reminder of a bill, which shows on this month's Money.
    var wantsBills = false
    /// Adding spending was asked for from outside the app. Money opens the page and clears this.
    var wantsEntry = false
    /// Setting up what tells Daijin of a payment was asked for. The map shows it and clears this.
    var hearingAsk: HearingAsk?

    let calendar = Calendar.autoupdatingCurrent
    /// How the app looks, when it may speak up, who sees a new photo.
    let preferences: Preferences
    /// Whether iOS lets Daijin notify.
    let permission = NoticePermission()
    /// The sample's own answers about who sees a photo. They go with it.
    var sampleAudience = AudienceDefaults()
    /// A backup opened from Files. The app shows what is in it and clears this.
    var backupToOpen: BackupFile?
    /// A bank's statement opened from Mail or Files. Money reads it, shows it and clears this.
    var statementToOpen: OpenedStatement?
    /// Daijin closed by itself lately. The app offers once to send a report, and clears this.
    var offersReport = false
    /// Face ID or the passcode before Money, if the user wants that.
    let moneyLock: MoneyLock
    let gmail: GmailModel
    let wallet: WalletModel
    let sms: MessageModel
    let mail: MessageModel
    let walletNotices: MessageModel
    let bankNotices: MessageModel
    /// Everything an automation on this iPhone hands over, apart from taps.
    var messages: [MessageModel] { [sms, mail, walletNotices, bankNotices] }
    let statements = StatementModel()
    let nudge: NudgeModel
    let dueReminder: DueReminderModel
    /// Friends: who is signed in, what they shared, and what goes to them.
    let social: SocialModel
    /// Where a visit's photo and thumbnail are.
    let moments: MomentFiles
    /// Where the iPhone is, once the user allowed it.
    let locator: Locator
    /// The camera, the half hour after a payment, and the reminder for it.
    let capture: CaptureModel
    /// Today's few stops on the map.
    let round: DailyRound
    /// What the Home Screen widget knows, and what a tap on it opens.
    let widget: WidgetCourier
    /// What Spotlight and Siri know of the journal, and what they open.
    let spotlight: SpotlightShelf
    /// "Visit deleted", and the way back.
    let visitOffer = VisitOffer()

    @ObservationIgnored private var vault: LedgerVault?
    @ObservationIgnored private var journalVault: JournalVault?
    /// Shared by the screen and by an automation that may run at the same moment.
    @ObservationIgnored private var opening: Task<LedgerVault, any Error>?
    @ObservationIgnored private var openingJournal: Task<JournalVault, any Error>?
    @ObservationIgnored private var readingCatalogue: Task<SeedCatalogue, Never>?
    @ObservationIgnored private var readingAtlas: Task<TownAtlas, Never>?
    @ObservationIgnored private var isOpening = false
    /// Something may have made it possible to open while a try was still running.
    @ObservationIgnored private var opensAgain = false
    @ObservationIgnored private var hasSwept = false
    @ObservationIgnored private var takingIn: Task<Void, Never>?
    /// The sources that were on when last looked, to notice a new one.
    @ObservationIgnored private var knownSources: Set<SourceChannel>?
    @ObservationIgnored private var isChanging = false
    /// Changes that wait for the one under way, first come, first served.
    @ObservationIgnored private var waitingForTurn: [CheckedContinuation<Void, Never>] = []
    /// The change asked for last, to tell a double tap from a second change.
    @ObservationIgnored private var lastTap: (tap: Tap, at: ContinuousClock.Instant, isWritten: Bool)?
    /// Goes up whenever the ledger or the journal may have changed.
    @ObservationIgnored private var changes = 0
    /// Counts the times the summaries were asked for. Only the newest answer is shown.
    @ObservationIgnored private var reads = 0
    /// What the summaries on screen were read from, and when.
    @ObservationIgnored private var shown: (changes: Int, at: Date)?
    @ObservationIgnored private let configuration: LaunchConfiguration
    /// The last period asked for, while it loads.
    @ObservationIgnored private var requestedPeriod: SpendingPeriod?
    private static let ledgerKey = "activeLedger"
    private static let unitKey = "homeUnit"
    private static let cityKey = "mapCity"
    private static let townKey = "mapTown"
    private static let startedKey = "startedOwn"
    private static let friendsOnMapKey = "mapFriends"
    private static let crashKey = "mentionedCrash"

    init(configuration: LaunchConfiguration) {
        self.configuration = configuration
        // First, so that everything after it knows the quiet hours.
        preferences = Preferences(defaults: configuration.defaults)
        moneyLock = MoneyLock(defaults: configuration.defaults, ask: configuration.asksOwner)
        gmail = configuration.gmail
        wallet = configuration.wallet
        sms = configuration.sms
        mail = configuration.mail
        walletNotices = configuration.walletNotices
        bankNotices = configuration.bankNotices
        nudge = NudgeModel(defaults: configuration.defaults, delivery: NotificationNudges())
        dueReminder = DueReminderModel(defaults: configuration.defaults, delivery: NotificationDues())
        social = SocialModel(configuration: configuration)
        moments = MomentFiles(journalDirectory: configuration.journalDirectory)
        locator = Locator(pretending: configuration.location)
        capture = CaptureModel(
            defaults: configuration.defaults, camera: configuration.camera,
            // A test never reaches Apple's servers, whatever it photographs.
            nearby: configuration.location == nil ? AppleNearbyPlaces() : NoNearbyPlaces(),
            usesLockScreen: configuration.feedsWidget
        )
        round = DailyRound(defaults: configuration.defaults)
        widget = WidgetCourier(shelf: configuration.feedsWidget ? WidgetShelf() : nil)
        spotlight = SpotlightShelf(defaults: configuration.defaults, isKept: configuration.feedsWidget)
        tab = configuration.startTab
        moneyPath = configuration.startPath
        gmail.app = self
        wallet.app = self
        for messages in messages { messages.app = self }
        statements.app = self
        capture.app = self
        social.attach(to: self)
        round.attach(to: self)
        widget.attach(to: self)
        spotlight.attach(to: self)
    }

    var isDemo: Bool { ledger == .demo }

    /// The active ledger. Only read once the app is past `opening`.
    var store: LedgerStore? { vault?.store(for: ledger) }

    /// Where real sources write, even while the sample is on screen.
    var personalStore: LedgerStore? { vault?.personal }

    /// The journal that goes with the ledger on screen: the sample has its own.
    /// It never holds an amount; ask `store` with the visits it gives.
    var journal: JournalStore? { journalVault?.store(for: ledger) }

    /// Where real visits are written, even while the sample is on screen.
    var personalJournal: JournalStore? { journalVault?.personal }

    /// What time it is for whoever looks at this ledger: the sample stands still. `now` is when Money was last read.
    var clock: Date { isDemo ? now : .now }

    var spendingAccounts: [Account] { accounts.filter { !$0.isArchived } }

    // MARK: - Opening

    /// Opens the files and shows the first screen. Whatever can wait comes after that.
    func open() async {
        guard !isOpening else { return opensAgain = true }
        guard phase == .opening || phase == .failed else { return }
        isOpening = true
        repeat {
            opensAgain = false
            await openScreen()
        } while opensAgain && (phase == .opening || phase == .failed)
        isOpening = false
        await catchUp()
    }

    private func openScreen() async {
        do {
            async let ledgers = openVault(), journals = openJournal()
            async let places: Void = loadCatalogue(), leftovers: Void = LeftoverFiles.clear()
            let vault = try await ledgers
            _ = try await journals
            readSettingsAgain()
            await places
            await leftovers
            capture.forgetOldQuestions()
            switch configuration.defaults.string(forKey: Self.ledgerKey).flatMap(LedgerKind.init) {
            case .demo?:
                try await loadDemo(vault)
                try await enter(.demo, of: vault)
            case .personal?:
                try await enter(.personal, of: vault)
            case nil:
                await takeInWaiting()
                // What the user has is never hidden behind onboarding.
                guard try await hasSomethingOfTheirOwn(vault) else { return phase = .getStarted }
                try await enter(.personal, of: vault)
            }
            try await reload()
        } catch {
            // An automation can start the app on a locked iPhone. That is no
            // failure: `unlocked` opens the ledger as soon as it can be read.
            phase = UIApplication.shared.isProtectedDataAvailable ? .failed : .opening
        }
    }

    /// After a restart of the iPhone, iOS may start Daijin before it was unlocked
    /// for the first time. No setting can be read then, and each looks as if it
    /// had never been set: Money open, photos for all friends. The ledger is as
    /// closed as they are, so once it opens they are read again.
    private func readSettingsAgain() {
        preferences.readAgain()
        moneyLock.readAgain()
        capture.readAgain()
        round.reminder.readAgain()
        spotlight.readAgain()
        social.readAgain()
        let homes = HomeTowns.remembered
        if homes != homeTowns { homeTowns = homes }
    }

    /// Puts a ledger on screen before its figures were read: the map doesn't
    /// need them, and Money shows them as they come.
    private func enter(_ kind: LedgerKind, of vault: LedgerVault) async throws {
        now = try await vault.store(for: kind).currentDate()
        requestedPeriod = SpendingPeriod(wantsWeek ? .week : homeUnit, containing: now, calendar: calendar)
        if kind == .personal { await settleMoney() }
        moneyPath = configuration.startPath
        ledger = kind
        journalRevision += 1
        settleIn()
    }

    /// The ledger on screen is another one, or the first.
    private func settleIn() {
        configuration.defaults.set(ledger.rawValue, forKey: Self.ledgerKey)
        phase = .ready
        social.show(ledger)
        widget.changed()
        widget.follow()
        spotlight.changed()
        spotlight.follow()
    }

    /// What waited until the first screen was there.
    private func catchUp() async {
        await takeInWaiting()
        await capture.refresh()
        await extendNudge()
        guard phase == .ready || phase == .getStarted else { return }
        if knownSources == nil { await noticeSources() }
        try? await followBackupPolicy()
        mentionCrash()
        gmail.refreshIfStale()
        sweepLater()
    }

    /// Says once that Daijin closed by itself. While something else is open it
    /// waits for the next launch, or for iOS to report it again.
    func mentionCrash() {
        guard phase == .ready, capture.session == nil, FrontScreen.covered == nil,
              let newest = TroubleLog.shared.kept.filter({ $0.kind == .crash }).map(\.day).max(),
              newest > configuration.defaults.object(forKey: Self.crashKey) as? Date ?? .distantPast
        else { return }
        configuration.defaults.set(newest, forKey: Self.crashKey)
        offersReport = true
    }

    /// The iPhone was unlocked, so the ledger can be read again.
    func unlocked() async {
        if phase == .opening || phase == .failed { await open() } else { await takeInWaiting() }
    }

    /// For work while Daijin is closed. `false` on a locked iPhone, where the ledger is sealed.
    func openLedger() async -> Bool {
        guard UIApplication.shared.isProtectedDataAvailable else { return false }
        return (try? await openVault()) != nil
    }

    private func openVault() async throws -> LedgerVault {
        if let vault { return vault }
        let directory = configuration.ledgerDirectory
        let task = opening ?? Task.detached { try LedgerVault(directory: directory) }
        opening = task
        defer { opening = nil }
        let opened = try await task.value
        if vault == nil { vault = opened }
        return vault ?? opened
    }

    /// The journal's two files. They can be read from the first unlock on, so an
    /// automation may open them while the ledger is still sealed.
    @discardableResult
    func openJournal() async throws -> JournalVault {
        if let journalVault { return journalVault }
        let directory = configuration.journalDirectory
        let task = openingJournal ?? Task.detached { try JournalVault(directory: directory) }
        openingJournal = task
        defer { openingJournal = nil }
        let opened = try await task.value
        if journalVault == nil {
            journalVault = opened
            opened.personal.audienceDefaults = preferences.audience
        }
        return journalVault ?? opened
    }

    /// Reads the starter places from the app, once. Without them a payment still
    /// counts; it only can't be placed by itself.
    func loadCatalogue() async {
        guard catalogue.places.isEmpty else { return }
        let task = readingCatalogue ?? Task.detached { Self.readCatalogue() }
        readingCatalogue = task
        catalogue = await task.value
    }

    /// Reads the towns from the app, once.
    func loadAtlas() async {
        guard atlas.towns.count == TownAtlas.empty.towns.count else { return }
        let task = readingAtlas ?? Task.detached {
            Bundle.main.url(forResource: "towns", withExtension: "tsv").flatMap { try? Data(contentsOf: $0) }.map(TownAtlas.init(table:)) ?? .empty
        }
        readingAtlas = task
        atlas = await task.value
    }

    private nonisolated static func readCatalogue() -> SeedCatalogue {
        let files = (Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("places-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? Data(contentsOf: $0) }
        return (try? SeedCatalogue(files: files)) ?? .empty
    }

    /// The sample ledger and the sample journal that stands on its payments.
    private func loadDemo(_ vault: LedgerVault) async throws {
        try await vault.loadDemo(calendar: calendar)
        let journals = try await openJournal()
        try await journals.loadDemo(alongside: vault.demo, calendar: calendar)
        journals.demo.audienceDefaults = sampleAudience
    }

    /// How the two files stood when the journal was last kept in step with the ledger.
    @ObservationIgnored private var journalStanding: JournalKeeper.Standing?

    /// Ties photos to the payments behind them and takes in eating-out payments at
    /// known places. Only ever the user's own ledger and journal, and safe to repeat.
    func keepJournal() async {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        do {
            let ledger = try await openVault().personal, journal = try await openJournal().personal
            await loadCatalogue()
            let (changes, standing) = try await JournalKeeper.run(
                after: journalStanding, journal: journal, ledger: ledger, catalogue: catalogue, homes: await namedHomes(), now: .now
            )
            journalStanding = standing
            if !changes.isEmpty { journalRevision += 1 }
        } catch {
            // Each step can be repeated, and the next visit to the app does.
        }
    }

    /// Brings Review forward from anywhere, such as a source in Settings. Not
    /// while the user has put Money away.
    func openReview() {
        guard isMoneyShown else { return }
        tab = .money
        moneyPath = [.review]
    }

    /// A screen changed the journal, so the others catch up.
    func journalChanged() { journalRevision += 1 }

    // MARK: - The map, from anywhere

    /// The one way into capture from a screen: the map's button and the strip.
    /// With a payment's window open, the photo answers it.
    func startCapture() {
        capture.begin()
    }

    /// The camera was asked for outside the app: by a control, Siri or a
    /// shortcut. Before the first launch is done there is no map for a photo.
    func openCamera() {
        let stored = configuration.defaults.string(forKey: Self.ledgerKey).flatMap(LedgerKind.init)
        guard let kind = phase == .ready ? ledger : stored else { return }
        // A real payment that waits for its photo goes before looking around the sample.
        capture.openFromOutside(in: capture.window == nil ? kind : .personal)
    }

    /// The app leaves the screen, and with it goes the way back from deleting a
    /// visit: what friends see must not wait for the next time it is opened.
    func leave() {
        endVisitOffer()
        if ledger == .personal { social.notices.schedule() }
        gmail.schedule()
        // Nothing half asked for opens on its own at the next visit.
        wantsEntry = false
        let moment = BorrowedMoment()
        Task {
            await social.finishBeforeLeaving()
            await widget.finish()
            await spotlight.finish()
            moment.end()
        }
    }

    /// A photo was kept as a visit. Its payment is tied to it where there is
    /// one, and nothing asks for that photo any more.
    func captured(in kind: LedgerKind) async {
        successes += 1
        if kind == .personal { await keepJournal() }
        await capture.windowUsed()
    }

    /// The camera or the save let the user down. Says so, and how to go on.
    func captureFailed(_ message: String) {
        failures += 1
        problem = message
    }

    /// Brings the map forward with this place's sheet open.
    func showPlace(_ id: Place.ID) {
        tab = .map
        placeToShow = id
    }

    /// A visit was added at this place: the map reloads, its pin lands (or
    /// bumps, if it was there) and the cat moves over.
    func visitAdded(at place: Place.ID) {
        arrival = Arrival(place: place, count: (arrival?.count ?? 0) + 1)
        journalRevision += 1
    }

    // MARK: - Photos that nothing shows any more

    // Rows first, then files, always: `JournalStore` explains why.

    /// Once in a launch, when nobody waits for the first screen any more, and
    /// never beside a restore or an erase.
    private func sweepLater() {
        guard !hasSwept else { return }
        hasSwept = true
        Task(priority: .utility) {
            try? await Task.sleep(for: .seconds(8))
            await takeTurn()
            await sweepJournal()
            endTurn()
        }
    }

    /// Removes the files of photos that were deleted or replaced more than
    /// thirty days ago, which ends the way back for them, and any that no row
    /// names. Whatever can still come back keeps its files.
    private func sweepJournal() async {
        guard let journal = journalVault?.personal, let sample = journalVault?.demo else { return }
        do {
            let names = try await journal.filesToSweep(discardedBefore: .now - JournalStore.keptAfterDelete)
            if !names.isEmpty {
                try await moments.remove(names)
                try await journal.didSweep(names)
            }
            try await moments.removeStrays(keeping: journal.namedFiles().union(sample.namedFiles()))
            // A window that old is nobody's any more.
            try await journal.forgetTapSpots(openedBefore: .now - 2 * 86_400)
            try await journal.pruneWindows(openedBefore: .now - 30 * 86_400)
        } catch {
            // The same names are handed out at the next launch.
        }
    }

    /// The city the user last picked on the map, for a journal without visits.
    var chosenCity: City? {
        get { configuration.defaults.string(forKey: Self.cityKey).flatMap(City.init(rawValue:)) }
        set {
            configuration.defaults.set(newValue?.rawValue, forKey: Self.cityKey)
            chosenTownID = nil
        }
    }

    /// The same for a town that is neither city, which has no list of places.
    private(set) var chosenTownID: Town.ID? {
        get { configuration.defaults.string(forKey: Self.townKey).map { Town.ID($0) } }
        set { configuration.defaults.set(newValue?.rawValue, forKey: Self.townKey) }
    }

    /// Known once the towns were read. The sample is where the sample says.
    var chosenTown: Town? { isDemo ? nil : chosenTownID.flatMap(atlas.town) }

    func choose(_ town: Town) {
        if let city = town.city { chosenCity = city } else { chosenTownID = town.id }
    }

    /// Whether the map has the places only friends went to. It does until it is switched off.
    var showsFriendsOnMap: Bool {
        get { configuration.defaults.object(forKey: Self.friendsOnMapKey) as? Bool ?? true }
        set { configuration.defaults.set(newValue, forKey: Self.friendsOnMapKey) }
    }

    /// Moves waiting taps, messages and notifications into the personal ledger. While the
    /// iPhone is locked they stay where they are, and the next unlock or launch
    /// continues. One round after another: an automation can ask while the app opens.
    func takeInWaiting() async {
        let before = takingIn
        let round = Task {
            await before?.value
            await takeInNow()
        }
        takingIn = round
        await round.value
    }

    private func takeInNow() async {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        do {
            let store = try await openVault().personal
            // One source that can't be read must not hold up the others. What
            // failed is still in its file, and Settings says how many wait.
            var hasChanged = false
            do { hasChanged = try await wallet.takeIn(to: store) } catch { await wallet.load() }
            for messages in messages {
                do { hasChanged = try await messages.takeIn(to: store) || hasChanged } catch { await messages.load() }
            }
            if hasChanged { changes += 1 }
            if hasChanged, phase == .ready, ledger == .personal { try await reload() }
        } catch {
            // Still locked, or not readable now. The next launch tries again.
        }
        // Whatever arrived, the journal gets its turn after it.
        await keepJournal()
    }

    func startWithDemo() async {
        // A reminder tapped before this must not lead away from the sample again.
        wantsWeek = false
        wantsBills = false
        wantsRound = false
        await attemptAlone {
            guard let vault else { return }
            try await loadDemo(vault)
            try await show(.demo)
        }
    }

    /// The first launch: the user's town and the places they said they want to go to.
    func startPersonal(in town: Town, saving places: [Place]) async {
        choose(town)
        if homeTowns.isEmpty { homeTowns = [town.id] }
        configuration.defaults.set(true, forKey: Self.startedKey)
        if let journal = personalJournal {
            for place in places {
                guard let kept = try? await journal.upsertPlace(place) else { continue }
                try? await journal.savePlace(kept.id)
            }
        }
        await startPersonal()
    }

    /// The user's own map and money. Whoever has only seen the sample so far says
    /// where they are first, as everybody does at the first launch.
    func startPersonal() async {
        guard await !hasNothingOfTheirOwn() else {
            returnToStart()
            skipsWelcome = true
            return
        }
        await attemptAlone { try await show(.personal) }
    }

    /// A payment, a visit or a place on the list, or the first launch behind them. Photos alone are enough.
    private func hasSomethingOfTheirOwn(_ vault: LedgerVault) async throws -> Bool {
        if configuration.defaults.bool(forKey: Self.startedKey) { return true }
        if try await vault.personal.entryCount() > 0 { return true }
        let journal = try await openJournal().personal
        if try await !journal.visits().isEmpty { return true }
        return try await !journal.savedPlaces().isEmpty
    }

    private func hasNothingOfTheirOwn() async -> Bool {
        guard phase == .ready, isDemo, !configuration.defaults.bool(forKey: Self.startedKey), let store = personalStore, let journal = personalJournal,
              let entries = try? await store.entryCount(), let visits = try? await journal.visits(), let saved = try? await journal.savedPlaces()
        else { return false }
        return entries == 0 && visits.isEmpty && saved.isEmpty
    }

    private func show(_ kind: LedgerKind) async throws {
        guard let vault else { return }
        // Load first: one ledger's numbers must never appear under the other's name.
        // The other ledger may live in another time, so it starts at its own now.
        let store = vault.store(for: kind)
        // A tapped reminder is about the week, whatever was open last.
        requestedPeriod = SpendingPeriod(wantsWeek ? .week : homeUnit, containing: try await store.currentDate(), calendar: calendar)
        let summaries = try await loadSummaries(from: store)
        // A different ledger is a different place: Money starts at its first page.
        if kind != ledger || phase != .ready { moneyPath = configuration.startPath }
        ledger = kind
        toast = nil
        journalRevision += 1
        apply(summaries)
        if kind == .personal { await settleMoney() }
        settleIn()
    }

    private func returnToStart() {
        configuration.defaults.removeObject(forKey: Self.ledgerKey)
        toast = nil
        today = nil
        report = nil
        requestedPeriod = nil
        cards = []
        reviewItems = []
        tab = configuration.startTab
        moneyPath = []
        journalRevision += 1
        skipsWelcome = false
        phase = .getStarted
        social.close()
    }

    // MARK: - Reading

    /// Picks up a new day or week when the app returns to the foreground.
    func refresh() async {
        // While it opens, everything is being read anyway.
        guard phase == .ready, !isOpening else { return }
        social.comeForward()
        social.notices.clearDelivered()
        await checkNoticePermission()
        await extendNudge()
        await takeInWaiting()
        await capture.refresh()
        await attempt { try await reloadIfOld() }
        // What came in while Daijin was closed waited for somebody to see it.
        nameNewAccounts()
        gmail.refreshIfStale()
        // A new day has its own photo and pick.
        widget.changed()
    }

    private struct Summaries {
        /// `reads` and `changes` when the reading began.
        var read: Int
        var changes: Int
        var now: Date
        var today: TodaySummary
        var askedPeriod: SpendingPeriod?
        var report: SpendingReport
        var cards: [CardStanding]
        var reviewItems: [ReviewItem]
        var accounts: [Account]
        var categories: [SpendingCategory]
    }

    private func loadSummaries(from store: LedgerStore) async throws -> Summaries {
        reads += 1
        let read = reads, changes = changes, before = now, now = try await store.currentDate()
        let asked = requestedPeriod
        var period = asked ?? SpendingPeriod(homeUnit, containing: now, calendar: calendar)
        // Whoever was looking at the current month still is after it ends.
        if period.contains(before), before < now, !period.contains(now) {
            period = SpendingPeriod(period.unit, containing: now, calendar: calendar)
        }
        return Summaries(
            read: read,
            changes: changes,
            now: now,
            today: try await store.today(now: now, calendar: calendar),
            askedPeriod: asked,
            report: try await store.spendingReport(for: period, now: now, calendar: calendar),
            cards: try await store.cardStandings(),
            reviewItems: try await store.reviewItems(now: now),
            accounts: try await store.accounts(includingArchived: true),
            categories: try await store.categories()
        )
    }

    private func apply(_ summaries: Summaries) {
        shown = (summaries.changes, .now)
        now = summaries.now
        today = summaries.today
        if let requestedPeriod, requestedPeriod != summaries.askedPeriod {
            // Another period was asked for meanwhile, and is on its way.
            Task { await show(requestedPeriod) }
        } else {
            report = summaries.report
            requestedPeriod = summaries.report.period
        }
        cards = summaries.cards
        // Reminders are about the user's own bills, never the sample's.
        if ledger == .personal { Task { await dueReminder.follow(preferences.money == .hidden ? [] : summaries.cards, calendar: calendar) } }
        reviewItems = summaries.reviewItems
        accounts = summaries.accounts
        categories = summaries.categories
        revision += 1
        // A card the mail named for the first time needs no question.
        nameNewAccounts()
    }

    private func reload() async throws {
        guard let store else { return }
        let summaries = try await loadSummaries(from: store)
        // The user may have switched ledgers while these were loading, or changed
        // something else: then a newer reading is on its way.
        guard store.kind == ledger, summaries.read == reads else { return }
        apply(summaries)
        if ledger == .personal { await settleMoney() }
    }

    /// Reads again only if something changed since, the day is another one, or
    /// an hour has passed: a payment dated later today counts from its time on.
    private func reloadIfOld() async throws {
        guard let store else { return }
        let current = try await store.currentDate()
        if let shown, shown.changes == changes, abs(shown.at.timeIntervalSinceNow) < 3_600, calendar.isDate(current, inSameDayAs: now) {
            now = current
            return
        }
        try await reload()
    }

    // MARK: - Home's period

    /// Week or month, as the user last left it.
    private var homeUnit: SpendingPeriod.Unit {
        configuration.defaults.string(forKey: Self.unitKey).flatMap(SpendingPeriod.Unit.init) ?? .month
    }

    /// Shows another week or month on Home. The last one asked for wins. Only the
    /// user's own choice between the two is remembered.
    func show(_ period: SpendingPeriod, remembersUnit: Bool = false) async {
        guard let store, period.interval.start <= now else { return }
        if remembersUnit { configuration.defaults.set(period.unit.rawValue, forKey: Self.unitKey) }
        requestedPeriod = period
        await attempt {
            let loaded = try await store.spendingReport(for: period, now: now, calendar: calendar)
            guard requestedPeriod == period, store.kind == ledger else { return }
            // The figures, the chart and the sections go to the other period as
            // one movement. The first report just stands there.
            withAnimation(report == nil ? nil : Motion.gentle(Motion.move)) { report = loaded }
        }
    }

    /// A report for a page opened from Home. Says why when there is none.
    func loadReport(for period: SpendingPeriod) async -> SpendingReport? {
        if let report, report.period == period { return report }
        var loaded: SpendingReport?
        await attempt { loaded = try await store?.spendingReport(for: period, now: now, calendar: calendar) }
        return loaded
    }

    /// A source added or removed something, so the screens catch up.
    func ledgerChangedOutside() async {
        changes += 1
        // Locked while mail was read in the background: the next look reads it.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        await attempt { try await followBackupPolicy() }
        await noticeSources()
        guard phase == .ready else { return }
        await attempt { try await reload() }
    }

    /// Mail was being read when iOS took the moment back. Nothing may be read or
    /// written now, so the next look finds what was saved.
    func ledgerWasCutShort() { changes += 1 }

    /// Keeps what was read from email out of the iPhone's own backup, and says whether that is so.
    private func followBackupPolicy() async throws {
        guard let vault else { return }
        try await vault.updateBackupPolicy()
        leavesPaymentsOut = try await vault.isLeftOutOfDeviceBackups()
    }

    /// Whoever turns on a source wants Money, also after putting it away.
    private func noticeSources() async {
        guard let store = personalStore, let on = try? await connectedSources(of: store) else { return }
        if let knownSources, !on.isSubset(of: knownSources) { preferences.money = .on }
        knownSources = on
        await capture.followSources()
    }

    // MARK: - Changing

    /// Runs one change, reloads, and offers undo when there is one.
    ///
    /// Returns whether the change was saved. Another change that comes meanwhile
    /// waits for its turn. A second tap on the same button is ignored, so nothing
    /// is recorded twice: the same words from the same line of code, while the
    /// first is being written or right after it was asked for.
    @discardableResult
    func perform(
        _ message: String?, waitsToBeSeen: Bool = false,
        file: String = #fileID, line: Int = #line,
        _ change: @Sendable (LedgerStore) async throws -> LedgerUndo?
    ) async -> Bool {
        if case .saved = await run(message, tap: Tap(place: "\(file):\(line)", message: message), waitsToBeSeen: waitsToBeSeen, change) { true } else { false }
    }

    private struct Tap: Equatable {
        var place: String
        var message: String?
    }

    private enum Outcome {
        case saved, ignored
        case failed(any Error)
    }

    /// Two taps closer together than this are one.
    private static let doubleTap: Duration = .milliseconds(600)

    private func run(
        _ message: String?,
        tap: Tap? = nil,
        waitsToBeSeen: Bool = false,
        _ change: @Sendable (LedgerStore) async throws -> LedgerUndo?
    ) async -> Outcome {
        guard let kind = store?.kind else { return .ignored }
        if let tap {
            if let lastTap, lastTap.tap == tap, !lastTap.isWritten || lastTap.at.duration(to: .now) < Self.doubleTap { return .ignored }
            lastTap = (tap, .now, false)
        }
        await takeTurn()
        // Written or not, the same tap may come again later.
        defer { if lastTap?.tap == tap { lastTap?.isWritten = true } }
        // The ledger it was meant for may have been left or erased meanwhile.
        guard phase == .ready, let store, store.kind == kind else {
            endTurn()
            return .ignored
        }

        let undo: LedgerUndo?
        do {
            undo = try await change(store)
        } catch {
            endTurn()
            lastTap = nil
            failures += 1
            report(error)
            return .failed(error)
        }
        // From here the change is saved, whatever happens to the screen, and the next one may begin.
        changes += 1
        endTurn()
        successes += 1
        if let message {
            toast = Toast(message: message, undo: undo, ledger: store.kind, waitsToBeSeen: waitsToBeSeen)
        }
        await refreshAfterSaving()
        return .saved
    }

    /// Waits until no other change is being written. Each turn is ended once.
    private func takeTurn() async {
        if isChanging {
            await withCheckedContinuation { waitingForTurn.append($0) }
        } else {
            isChanging = true
        }
    }

    /// Hands the turn to whoever waited longest.
    private func endTurn() {
        if waitingForTurn.isEmpty { isChanging = false } else { waitingForTurn.removeFirst().resume() }
    }

    private func refreshAfterSaving() async {
        do {
            try await reload()
        } catch {
            problem = "Your change was saved, but the screen couldn’t update. Unlock your iPhone and reopen Daijin."
        }
    }

    func undo(_ toast: Toast) async {
        // The offer goes at once, so a second tap finds nothing to undo.
        guard let undo = toast.undo, self.toast?.id == toast.id else { return }
        self.toast = nil
        guard toast.ledger == ledger else { return }
        let outcome = await run("Undone") { store in
            try await store.undo(undo)
            return nil
        }
        guard case .failed(let error) = outcome else { return }
        // Keep the offer after a passing failure: it is the only way back. When
        // the ledger itself refuses, trying again can't help.
        self.toast = error is LedgerError ? nil : toast
    }

    func dismissToast(_ id: Toast.ID) {
        if toast?.id == id { toast = nil }
    }

    /// The toast whose time runs. `nil` while it still waits for Money to be seen.
    var toastInFront: Toast.ID? {
        guard let toast, !toast.waitsToBeSeen || isMoneyInFront else { return nil }
        return toast.id
    }

    /// From here on it goes like any other, wherever the user goes next.
    func toastWasSeen(_ id: Toast.ID) {
        if toast?.id == id { toast?.waitsToBeSeen = false }
    }

    /// Money is on screen with nothing over it. The first of `problemPresenters`
    /// is the app itself, and each sheet adds one.
    private var isMoneyInFront: Bool {
        tab == .money && !isMoneyLocked && capture.session == nil && !offersReport && problemPresenters.count < 2
    }

    private func attempt(ifInterrupted message: String? = nil, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            report(error, message)
        }
    }

    /// For changes of a whole ledger. Waits for a running change instead of
    /// racing it, and holds back new ones until it is done.
    private func attemptAlone(ifInterrupted message: String? = nil, _ work: () async throws -> Void) async {
        await takeTurn()
        defer { endTurn() }
        await attempt(ifInterrupted: message, work)
        changes += 1
    }

    func report(_ error: any Error, _ message: String? = nil) {
        // Work that was called off, such as leaving a screen while it loads.
        if error is CancellationError { return }
        problem = message ?? (error as? LedgerError)?.errorDescription ?? (error as? StatementError)?.errorDescription
            ?? "Daijin couldn’t read or save your payments. Unlock your iPhone and try again. Nothing was changed."
    }

    // MARK: - Demo and erase

    /// `nil` when the count could not be read, in which case the reason is shown.
    func entriesAddedInDemo() async -> Int? {
        var count: Int?
        await attempt { count = try await vault?.entriesAddedInDemo() }
        return count
    }

    func clearDemo(keepingMyEntries: Bool) async {
        let interrupted = "Clearing the sample data didn’t finish. Your own payments and visits are safe. Unlock your iPhone and clear it again."
        await attemptAlone(ifInterrupted: interrupted) {
            guard let vault else { return }
            var kept = 0
            if keepingMyEntries { kept = try await vault.keepEntriesAddedInDemo(calendar: calendar) }
            try await vault.clearDemo()
            try await clearDemoJournal()
            if try await hasSomethingOfTheirOwn(vault) {
                try await show(.personal)
                toast = Toast(
                    message: kept > 0 ? "Sample data cleared. Your entries were kept." : "Sample data cleared",
                    undo: nil,
                    ledger: .personal
                )
            } else {
                returnToStart()
            }
        }
    }

    /// Empties the sample journal, and removes the photos only it names. The
    /// user's own journal isn't opened for this, and its photos stay.
    private func clearDemoJournal() async throws {
        // The rows go first and say which files they named.
        let names = try await openJournal().clearDemo()
        try await moments.remove(names)
        try await social.clearSample()
    }

    // MARK: - Backup

    /// Brings a checked backup into the user's own journal, and into their
    /// ledger where they asked for the money too. Returns what was added, or
    /// `nil` after saying why nothing was.
    func bringBack(_ backup: CheckedBackup, _ way: Backup.Way, withMoney: Bool, progress: @escaping @Sendable (Double) -> Void) async -> Backup.Outcome? {
        endVisitOffer()
        var outcome: Backup.Outcome?
        var failure: (any Error)?
        await attemptAlone {
            let vault = try await openVault(), journals = try await openJournal(), folder = moments.directory
            var restore = {
                outcome = try await Backup.restore(
                    backup, way, withMoney: withMoney, into: journals.personal, vault.personal, photos: folder, progress: progress
                )
            }
            let replacesMoney = way == .replace && withMoney && backup.contents.hasMoney
            if replacesMoney {
                // As for erasing: a payment that arrives meanwhile would be lost
                // with the old ledger. The backup knows no connections, so each
                // source is switched on again by the user.
                for messages in messages {
                    let inner = restore
                    restore = { try await messages.forget(whileErasing: inner) }
                }
                let inner = restore
                restore = { try await self.wallet.forget(whileErasing: inner) }
            }
            do { try await restore() } catch { failure = error }
            guard let outcome else { return }
            if replacesMoney {
                gmail.forget()
                statements.forget()
            }
            // From here it is saved. What is left is tidying up.
            try? await moments.remove(outcome.obsoleteFiles)
            moments.forgetPictures()
            try? await followBackupPolicy()
            // What came out of a file is still in it.
            let madeAt = backup.contents.madeAt
            if preferences.lastBackupAt == nil { preferences.lastBackupAt = madeAt }
            if withMoney, backup.contents.hasMoney, preferences.lastMoneyBackupAt == nil { preferences.lastMoneyBackupAt = madeAt }
            if way == .replace { await take(backup.settings) }
            // Off the sample, where nobody would see it.
            try await show(.personal)
        }
        if let failure, !(failure is CancellationError) {
            report(failure, (failure as? BackupError)?.errorDescription ?? "The backup couldn’t be brought back. Unlock your iPhone, check that it has room, and try again. Nothing was changed.")
        }
        if outcome != nil { successes += 1 } else { failures += failure is CancellationError ? 0 : 1 }
        return outcome
    }

    /// How the user has the app, for a backup.
    var settingsToKeep: BackupSettings {
        var settings = BackupSettings()
        settings.look = preferences.look.rawValue
        settings.notices = preferences.notices
        settings.audience = preferences.audience
        settings.homeTowns = homeTowns
        settings.city = chosenCity?.rawValue
        settings.town = chosenTownID
        settings.moneyUnit = homeUnit.rawValue
        settings.journalLayout = JournalLayout.remembered.rawValue
        settings.showsFriendsOnMap = showsFriendsOnMap
        settings.isInSpotlight = spotlight.isOn
        let pick = round.reminder.setting
        settings.reminders = .init(
            weekly: nudge.plan.nudge, bill: dueReminder.reminder, pick: pick.isOn ? .init(hour: pick.hour, minute: pick.minute) : nil,
            photo: capture.reminderIsOn
        )
        return settings
    }

    /// Puts a backup's settings in place. One it doesn't have, or that this
    /// Daijin doesn't know, stays as it is.
    private func take(_ settings: BackupSettings) async {
        if let look = settings.look.flatMap(Preferences.Look.init) { preferences.look = look }
        if let audience = settings.audience {
            // Never to more people than now: a backup may be from before the user thought better of it.
            let kept = preferences.audience.narrowed(by: audience)
            preferences.setAudience(kept)
            personalJournal?.audienceDefaults = kept
        }
        if let towns = settings.homeTowns { homeTowns = towns }
        if let city = settings.city.flatMap(City.init(rawValue:)) { chosenCity = city }
        // After the city, which forgets the town.
        if let town = settings.town { chosenTownID = town }
        if let unit = settings.moneyUnit.flatMap(SpendingPeriod.Unit.init) { configuration.defaults.set(unit.rawValue, forKey: Self.unitKey) }
        if let layout = settings.journalLayout.flatMap(JournalLayout.init) { JournalLayout.remembered = layout }
        if let shows = settings.showsFriendsOnMap { showsFriendsOnMap = shows }
        if let isIn = settings.isInSpotlight, isIn != spotlight.isOn { spotlight.setOn(isIn) }
        if let notices = settings.notices { await setNotices(notices) }
        // iOS asks for each iPhone. After its no they stay off here, as after any other.
        guard let reminders = settings.reminders else { return }
        if let weekly = reminders.weekly { await nudge.turnOn(weekly, calendar: calendar) }
        if let bill = reminders.bill { await dueReminder.turnOn(bill, calendar: calendar) }
        if let pick = reminders.pick {
            await round.reminder.move(hour: pick.hour, minute: pick.minute)
            await round.reminder.turn(on: true)
        }
        if reminders.photo == true { await capture.setReminder(true) }
        await permission.check()
    }

    /// What a backup or a report counts, from the ledger on screen.
    func makeReport() async -> ProblemReport {
        var counts = ProblemReport.Counts()
        if let journal {
            let visits = (try? await journal.visits()) ?? []
            counts.visits = visits.count
            counts.photos = visits.count { $0.moment != nil }
            counts.places = (try? await journal.places().count) ?? 0
        }
        counts.entries = (try? await store?.entryCount()) ?? 0
        counts.waitingInReview = reviewItems.count
        counts.friends = social.friends.count
        var sources: [SourceChannel] = []
        if !isDemo {
            if wallet.isOn { sources.append(.wallet) }
            if gmail.isConnected { sources.append(.email) }
            sources += messages.filter(\.isOn).map(\.channel)
        }
        return ProblemReport(
            version: AppVersion.full, model: AppVersion.model, system: UIDevice.current.systemVersion, isSample: isDemo, sources: sources,
            isSignedIn: social.isSignedIn, counts: counts, troubles: TroubleLog.shared.kept
        )
    }

    /// Leaves nothing on this iPhone, including anything typed into the sample.
    func eraseEverything() async {
        let interrupted = "Erasing didn’t finish, so something may still be here. Unlock your iPhone and erase again."
        await attemptAlone(ifInterrupted: interrupted) {
            guard let vault else { return }
            isErasing = true
            defer {
                isErasing = false
                // Cut short, Friends is still there and comes back.
                if phase == .ready { social.show(ledger) }
            }
            await gmail.load()
            // Before the journal is emptied, which would read as taking every visit back.
            try await social.eraseEverything()
            // Every source refuses new payments until the ledger is empty.
            let journals = try await openJournal(), moments = moments
            var erase = {
                try await vault.clearDemo()
                try await vault.personal.eraseAllRecords()
                // The rows go first and say which files they named.
                let names = try await journals.clearDemo() + journals.personal.eraseAllRecords()
                try await moments.remove(names)
                // And whatever else is in the folder, such as a file half written.
                try await moments.removeAll()
            }
            for messages in messages {
                let inner = erase
                erase = { try await messages.forget(whileErasing: inner) }
            }
            try await wallet.forget(whileErasing: erase)
            gmail.forget()
            statements.forget()
            capture.forget()
            visitOffer.withdraw()
            round.forget()
            await nudge.forget(calendar: calendar)
            await dueReminder.forget(calendar: calendar)
            widget.forget()
            await spotlight.forget()
            // How the user left the screens says something about them too.
            for key in [Self.cityKey, Self.townKey, Self.unitKey, Self.startedKey] { configuration.defaults.removeObject(forKey: key) }
            JournalLayout.forget()
            homeTowns = []
            HomeTowns.forget()
            configuration.defaults.removeObject(forKey: Self.friendsOnMapKey)
            configuration.defaults.removeObject(forKey: Self.crashKey)
            // The name this iPhone had for notices, which `PushDesk` makes up again.
            configuration.defaults.removeObject(forKey: "social.pushDevice")
            for key in ["lastPaidFrom", "lastPaidWith", "offeredBillReminder", MapsApp.key] { UserDefaults.standard.removeObject(forKey: key) }
            preferences.forget()
            preferences.applyLook()
            moneyLock.forget()
            knownSources = nil
            statementToOpen = nil
            backupToOpen = nil
            await LeftoverFiles.clear()
            await LeftoverFiles.clearInbox()
            sampleAudience = AudienceDefaults()
            journals.personal.audienceDefaults = AudienceDefaults()
            journals.demo.audienceDefaults = AudienceDefaults()
            TroubleLog.shared.forget()
            try await followBackupPolicy()
            returnToStart()
        }
    }
}

/// A little time from iOS after the app has left the screen, to finish one thing.
final class BorrowedMoment {
    private var pass = UIBackgroundTaskIdentifier.invalid

    init() {
        pass = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard pass != .invalid else { return }
        UIApplication.shared.endBackgroundTask(pass)
        pass = .invalid
    }
}
