import DaijinCore
import ImageIO
import Observation
import UIKit

/// One opening of the camera, from the viewfinder to the kept visit.
///
/// From the shutter on the photo is a draft (`CaptureDraft`), which outlives a
/// crash and nothing else. Only Keep makes a visit of it: the two files first,
/// then the row. Where it was may be answered after that.
@Observable
final class CaptureSession: Identifiable {
    enum Stage: Equatable {
        case camera
        /// The look before keeping.
        case look
        /// Kept, and nobody knows yet where it was.
        case place
        /// Kept, and it earned a stamp.
        case stamp
    }

    /// Why Keep didn't keep.
    enum KeepProblem: Identifiable {
        case full, other

        var id: Self { self }
    }

    /// A photo that was taken and not kept, for going back to it.
    struct Last {
        var draft: CaptureDraft
        var photo: Data
        var image: UIImage
        /// Taken again by the user. Otherwise they left with it on screen.
        var isRetaken = false
    }

    enum CameraState: Equatable {
        case starting, ready
        /// The user said no to the camera.
        case refused
        case unavailable
    }

    let id = UUID()
    /// The journal the visit goes to: the user's own, or the sample's while
    /// looking around it. A payment's window always means the user's own.
    let kind: LedgerKind
    /// A visit of today that has no photo yet, or is getting another one. The
    /// photo then goes to it, and there is no new visit.
    private(set) var visit: Visit?
    /// The payment this photo answers, if one opened the camera.
    private(set) var window: CaptureWindow?
    private(set) var stage = Stage.camera {
        didSet { if stage != oldValue { step += 1 } }
    }
    /// Counts the stages gone through, for the order they lie in on screen.
    private(set) var step = 0
    private(set) var cameraState = CameraState.starting
    private(set) var status = CameraStatus()
    private(set) var preview: CameraPreview?
    var flash = CameraFlash.off
    private(set) var isTaking = false
    /// The camera is changing lenses, and has no picture meanwhile.
    private(set) var isFlipping = false
    /// Counts photos taken, for the hand to feel.
    private(set) var shots = 0
    /// The photo being looked at.
    private(set) var image: UIImage?
    private(set) var takenAt: Date?
    /// Where this is, once that is clear or the user said so.
    private(set) var place: Place?
    /// Up to three places it may be, when it isn't clear.
    private(set) var choices: [Place] = []
    private(set) var isFinding = false
    /// What you had.
    var note = ""
    /// What the user had at this place before, as chips.
    private(set) var usual: [String] = []
    /// Who is there, by the names the user gave them. Kept with the visit, and
    /// only in the user's own journal.
    var company: [String] = []
    /// Who was there before, most often first.
    private(set) var knownCompany: [String] = []
    /// Who sees it, once the user said so. Until then it follows the place.
    private var chosenAudience: Visit.Audience?
    /// "Back after 8 months", at a place the user used to come to.
    private(set) var back: String?
    /// "You wanted Asha’s ghee roast", where the user saved a friend's visit.
    private(set) var wish: String?
    /// What the payment behind the window came to, in whole rupees.
    private(set) var amount: String?
    /// The bill in the photo is worth a word, which is said once.
    private var mentionsBill = false
    private(set) var isKeeping = false
    var keepProblem: KeepProblem?
    /// The photo before this one, or the one the camera was left with.
    private(set) var last: Last?
    /// Apple named the place and guessed its kind, and it is new to the journal.
    private(set) var asksKind = false
    /// The visit, from the moment it is kept.
    private(set) var kept: Visit?
    /// It holds the first photo in the user's journal.
    private(set) var isFirstEver = false
    /// Once, after a stamp: "Take your photo" after paying, and what sets it off.
    private(set) var offer: CaptureModel.Offer?
    /// What keeping the visit earned: the place's first stamp, or its fifth visit's.
    private(set) var stamps: [Stamp.Kind] = []
    /// How the stamp is cut: by the kind of place, or by the town the first time there.
    private(set) var art = StampArt.first
    /// One more thing worth saying about the visit just kept, such as "First
    /// time in Indiranagar". A line under the stamp, and none without it.
    var fact: String?
    var isSearching = false
    /// Said under the photo after `saveToPhotos`.
    private(set) var wasSavedToPhotos = false

    @ObservationIgnored private weak var model: CaptureModel?
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var shot: CameraShot?
    @ObservationIgnored private var fix: PlaceMatcher.Fix?
    /// Where the shutter was pressed. Goes on when the user picks a place first.
    @ObservationIgnored private var fixing: Task<Void, Never>?
    @ObservationIgnored private var finding: Task<Void, Never>?
    /// What the finder came up with. Its spots are Apple's, not the user's.
    @ObservationIgnored private var found: Set<Place.ID> = []
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var awaiting: String?
    @ObservationIgnored private var choseSelf = false
    /// The place the matcher was sure of, before the user said anything.
    @ObservationIgnored private var suggested: Place.ID?
    /// Payments that turned out to be for something else.
    @ObservationIgnored private var refusedWindows: Set<String> = []
    /// The friend whose visit was the reason to come here.
    @ObservationIgnored private var wishedBy: String?
    @ObservationIgnored private var hasPrepared = false
    @ObservationIgnored private var zooming: Task<Void, Never>?
    @ObservationIgnored private var wantedZoom: (zoom: CGFloat, isGliding: Bool)?
    #if DEBUG
    @ObservationIgnored var debug: CaptureDebug.Preset?
    #endif

    /// - Parameters:
    ///   - awaiting: A window to read once the journal is open, when a
    ///     notification started the app.
    ///   - visit: The visit the photo is for, with its place, when it has one already.
    init(
        model: CaptureModel, app: AppModel, kind: LedgerKind, window: CaptureWindow?, awaiting: String? = nil, visit: Visit? = nil, place: Place? = nil
    ) {
        self.visit = visit
        self.place = place
        choseSelf = place != nil
        note = visit?.note ?? ""
        self.model = model
        self.app = app
        self.kind = kind
        self.window = window
        self.awaiting = awaiting
    }

    private var camera: (any CameraService)? { model?.camera(for: kind) }

    private var journal: JournalStore? {
        get async { try? await app?.openJournal().store(for: kind) }
    }

    // MARK: - Opening

    /// Starts the camera, looks for where the iPhone is if it may, and reads what
    /// is already known: the window's payment and, where one place is plain, its name.
    func prepare() async {
        guard !hasPrepared, let app else { return }
        hasPrepared = true
        if stage == .look { return await prepareLook() }
        if let awaiting, let found = try? await app.openJournal().personal.window(awaiting), found.isOpen(at: .now) { window = found }
        if window?.isOpen(at: .now) == false { window = nil }
        await startCamera()
        // Closed while it was starting: nothing may start looking for the user now.
        guard !isClosed else { return }
        app.locator.startFixing()
        #if DEBUG
        if await applyDebug() { return }
        #endif
        await loadCompany()
        await loadLast()
        await loadAmount()
        if visit != nil, place != nil { await loadUsual() }
        await findEarly()
    }

    /// The same for a photo that was there first.
    private func prepareLook() async {
        if isFresh { app?.locator.startFixing() }
        await loadCompany()
        await loadAmount()
        if place == nil { findPlace() } else { await loadUsual() }
    }

    /// The photo the camera was left with, for as long as it is on disk.
    private func loadLast() async {
        guard last == nil, kind == .personal, let found = await model?.lastLeft(), found.draft.visit == visit?.id, stage == .camera, !isTaking else { return }
        last = found
    }

    private func startCamera() async {
        guard let camera else { return }
        camera.onBreak = { [weak self] in self?.cameraBroke() }
        do {
            let started = try await camera.start()
            // Closed while it was starting: a camera nobody looks through goes off.
            guard !isClosed else {
                // Unless the camera was opened again meanwhile: it is the same one.
                if model?.session?.kind != kind { await camera.stop() }
                return
            }
            status = started
            preview = camera.preview
            cameraState = .ready
        } catch CameraProblem.refused {
            cameraState = .refused
        } catch {
            cameraState = .unavailable
        }
    }

    /// It stopped by itself. The page says so and offers another try.
    private func cameraBroke() {
        guard stage == .camera, !isClosed else { return }
        preview = nil
        cameraState = .unavailable
    }

    /// The app is in front again, or the user asked for another try. iOS may
    /// have taken the camera away meanwhile, or handed it back. Nothing happens
    /// to one that is running.
    func resumeCamera() async {
        guard hasPrepared, stage == .camera, cameraState != .starting, !isTaking else { return }
        await startCamera()
    }

    /// The user allowed location, here or in the iPhone's settings.
    func locationAllowed() {
        guard !isClosed, stage == .camera || isFresh else { return }
        app?.locator.startFixing()
        if stage == .look || stage == .place, place == nil, !isFinding, fix == nil { findPlace() }
    }

    /// Closes the camera screen. A kept visit lands on the map as it goes, and
    /// one without a place opens in Journal, where it can still be given one. A
    /// photo that wasn't kept waits at the camera for a day, unless it was
    /// taken again.
    func close() {
        if stage == .look { saveDraft(wasLeft: true) }
        if stage == .camera, last?.isRetaken == true { drafts?.remove() }
        isClosed = true
        finding?.cancel()
        fixing?.cancel()
        app?.locator.stopFixing()
        let camera = camera
        model?.end()
        Task { [weak model, kind] in
            if model?.session?.kind != kind { await camera?.stop() }
        }
        guard let kept, let app, kind == app.ledger else { return }
        if stage == .place {
            app.tab = .journal
            app.visitToShow = kept.id
            app.journalChanged()
        } else if visit == nil, let place = kept.placeID {
            app.tab = .map
            app.visitAdded(at: place)
        } else {
            // It stood on the map before.
            app.journalChanged()
        }
    }

    // MARK: - The draft

    /// Only the user's own photos are worth it. The sample has its pictures anyway.
    private var drafts: DraftShelf? {
        #if DEBUG
        if debug != nil { return nil }
        #endif
        return kind == .personal ? model?.drafts : nil
    }

    private func draft(of shot: CameraShot, wasLeft: Bool = false) -> CaptureDraft {
        CaptureDraft(
            takenAt: shot.takenAt, lens: shot.lens, coordinate: fix?.coordinate, accuracy: fix?.accuracy, window: window, visit: visit?.id,
            place: choseSelf ? place : nil, note: note, company: company, audience: chosenAudience, wasLeft: wasLeft
        )
    }

    /// Writes down what was said about the photo so far, as the app may not come back.
    func saveDraft(wasLeft: Bool = false) {
        guard stage == .look, kept == nil, let shot, let drafts else { return }
        let draft = draft(of: shot, wasLeft: wasLeft)
        Task { await drafts.update(draft) }
    }

    /// The photo before this one is the one to look at after all.
    func useLast() {
        guard stage == .camera, !isTaking, let last else { return }
        take(up: last)
        // From here on it is as if it were never left.
        saveDraft()
        findPlaceAgain()
    }

    /// Puts a photo that was there before on the look page.
    func take(up last: Last) {
        let draft = last.draft
        shot = CameraShot(data: last.photo, lens: draft.lens, takenAt: draft.takenAt)
        image = last.image
        takenAt = draft.takenAt
        fix = draft.fix
        // The payment that waits now isn't this photo's, unless both are of just now.
        window = draft.window ?? (isFresh ? window : nil)
        note = draft.note
        company = draft.company
        chosenAudience = draft.audience
        if let said = draft.place {
            place = said
            choseSelf = true
        } else if visit?.placeID == nil {
            // What is around the iPhone now needn't be where the photo was taken.
            place = nil
            choseSelf = false
        }
        choices = []
        amount = nil
        self.last = nil
        stage = .look
    }

    private func findPlaceAgain() {
        Task { await loadAmount() }
        if choseSelf { Task { await loadUsual() } } else { findPlace() }
    }

    /// Whether the iPhone is still where the photo was taken.
    private var isFresh: Bool { takenAt.map { abs($0.timeIntervalSinceNow) < 600 } ?? true }

    /// How long the window still runs. Zero without one.
    func remaining(at moment: Date) -> TimeInterval { window?.remaining(at: moment) ?? 0 }

    // MARK: - The camera

    /// Closer or further away, as far as the lens goes. While one step is under
    /// way only the newest wish waits: a pinch has many.
    func zoom(to zoom: CGFloat, isGliding: Bool = false) {
        guard cameraState == .ready, !isTaking, !isFlipping, let camera else { return }
        status.zoom = zoom.limited(to: status.zoomRange)
        wantedZoom = (status.zoom, isGliding)
        guard zooming == nil else { return }
        zooming = Task {
            while let next = wantedZoom {
                wantedZoom = nil
                await camera.zoom(to: next.zoom, isGliding: next.isGliding)
            }
            zooming = nil
        }
    }

    /// Sharp and bright at a point of the lens.
    func focus(at point: CGPoint) {
        guard cameraState == .ready, let camera else { return }
        Task { await camera.focus(at: point) }
    }

    func flip() async {
        guard cameraState == .ready, !isTaking, !isFlipping, let camera else { return }
        isFlipping = true
        defer { isFlipping = false }
        // The old lens goes dark before the new one shows.
        try? await Task.sleep(for: Motion.fadeDuration)
        if let flipped = try? await camera.flip() {
            status = flipped
            preview = camera.preview
            if !flipped.hasFlash { flash = .off }
        }
    }

    func take() async {
        guard stage == .camera, cameraState == .ready, !isTaking, !isFlipping, let camera, let model else { return }
        isTaking = true
        defer { isTaking = false }
        do {
            let shot = try await camera.take(flash: flash)
            guard let image = await Self.picture(of: shot.data) else { throw CameraProblem.failed }
            self.shot = shot
            self.image = image
            takenAt = shot.takenAt
            shots += 1
            last = nil
            mentionsBill = !model.hasShownBillLine
            stage = .look
            adoptWindow()
            if let drafts {
                let draft = draft(of: shot)
                Task { await drafts.put(draft, photo: shot.data) }
            }
            findPlace()
            // The ledger may not have been open yet when the camera was.
            if amount == nil { Task { await loadAmount() } }
        } catch {
            app?.captureFailed("The photo wasn’t taken. Try again.")
        }
    }

    /// Back to the camera, without a question: the photo can be had back there
    /// until the next one is taken.
    func retake() {
        guard stage == .look, !isKeeping, let shot, let image else { return }
        saveDraft(wasLeft: true)
        last = Last(draft: draft(of: shot, wasLeft: true), photo: shot.data, image: image, isRetaken: true)
        finding?.cancel()
        fixing?.cancel()
        fix = nil
        isFinding = false
        // The picture stays with the screen that is fading away.
        self.shot = nil
        stage = .camera
        // After a launch that opened on the photo it hasn't run yet.
        Task { await startCamera() }
    }

    /// The photo for the screen, upright and no larger than it is shown.
    nonisolated static func picture(of data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_600,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
    }

    // MARK: - The place

    /// Before the shutter: a place is named on top only when it is plain.
    private func findEarly() async {
        guard let app, let journal = await journal else { return }
        // A notification can open the camera before the app has read these.
        await app.loadCatalogue()
        let fix = await app.locator.fix(waitingUpTo: .seconds(2)) ?? window?.fix
        guard !isClosed else { return }
        let found = await PlaceFinder.find(
            fix: fix, shopKey: window?.merchantKey, at: kind == .demo ? app.now : .now, homes: await app.namedHomes(in: kind), journal: journal,
            catalogue: app.catalogue, nearby: NoNearbyPlaces()
        )
        guard stage == .camera, !choseSelf, let winner = found.winner else { return }
        place = winner
        await loadUsual()
    }

    /// At the shutter: a fix, everything nearby, and the matcher's answer. A
    /// photo that has its fix keeps it.
    private func findPlace() {
        guard let app, let model else { return }
        fixing?.cancel()
        let fixing = Task {
            guard fix == nil else { return }
            // Where the shutter was pressed. Failing that, where Shortcuts said the tap was.
            let here = await app.locator.fix()
            guard !Task.isCancelled else { return }
            fix = (isFresh ? here : nil) ?? window?.fix
            saveDraft()
        }
        self.fixing = fixing
        guard !choseSelf else { return }
        finding?.cancel()
        isFinding = true
        finding = Task {
            guard let journal = await journal else {
                isFinding = false
                return
            }
            await app.loadCatalogue()
            await fixing.value
            guard !Task.isCancelled else { return }
            let found = await PlaceFinder.find(
                fix: fix, shopKey: window?.merchantKey, at: kind == .demo ? app.now : takenAt ?? .now, homes: await app.namedHomes(in: kind),
                journal: journal, catalogue: app.catalogue, nearby: model.nearby
            )
            guard !Task.isCancelled else { return }
            self.found = Set(([found.winner].compactMap(\.self) + found.choices).map(\.id))
            if !choseSelf {
                place = found.winner
                choices = found.choices
                suggested = found.winner?.id
            }
            if kept == nil { await checkWindow(in: journal) }
            isFinding = false
            if stage == .place, !choseSelf, let place { await settle(place) } else { await loadUsual() }
        }
    }

    /// What is in the way of finding the place by itself.
    enum Hindrance {
        /// iOS hasn't been asked, or only gives the part of town.
        case notAsked
        case refused
    }

    var hindrance: Hindrance? {
        guard kind == .personal, isFresh, fix == nil, let locator = app?.locator else { return nil }
        switch locator.access {
        case .unknown: return .notAsked
        case .allowed: return locator.isRough ? .notAsked : nil
        case .refused: return .refused
        }
    }

    /// "Find it for me": iOS asks now, where the reason is on screen.
    func findForMe() async {
        guard let app, hindrance == .notAsked, !isFinding else { return }
        await app.locator.askToBeFound()
        if app.locator.access == .allowed { locationAllowed() }
    }

    /// Takes the photo off a payment that was made somewhere else: too far from
    /// here, or at a shop the user has given another place. The payment goes on
    /// waiting for its own.
    private func checkWindow(in journal: JournalStore) async {
        guard let window else { return }
        if let tap = window.fix, let fix, tap.coordinate.distance(to: fix.coordinate) > max(300, 2 * (tap.accuracy + fix.accuracy)) {
            return refuseWindow()
        }
        // A place the user picked for this very payment corrects the old answer.
        guard !choseSelf, let place, let shop = window.merchantKey, let remembered = try? await journal.rememberedShops() else { return }
        let answers = remembered.places(for: shop)
        if !answers.isEmpty, !answers.contains(place.id), PlaceMatcher.nameLikeness(shop, to: PlaceCandidate(place)) < 0.6 { refuseWindow() }
    }

    /// "Not this payment".
    func refuseWindow() {
        guard let window else { return }
        refusedWindows.insert(window.sourceItemID)
        self.window = nil
        amount = nil
    }

    /// The user said where this is: one of the choices, or a place from search.
    ///
    /// - Parameter isPlaced: Its spot was set by the user or known before, so
    ///   the photo's own doesn't take its place.
    func choose(_ chosen: Place, isPlaced: Bool = false) {
        if isPlaced { found.remove(chosen.id) }
        if stage == .place {
            isSearching = false
            choseSelf = true
            finding?.cancel()
            isFinding = false
            Task { await settle(chosen) }
            return
        }
        finding?.cancel()
        isFinding = false
        place = chosen
        choseSelf = true
        isSearching = false
        Task { await loadUsual() }
    }

    /// What kind of place it is, for one that Apple named.
    func setKind(_ category: PlaceCategory) {
        guard asksKind, !isKeeping else { return }
        place?.category = category
    }

    /// A payment made while the camera was open: the photo answers it after all.
    private func adoptWindow() {
        guard visit == nil, window == nil, kind == .personal, let open = model?.window, open.isOpen(at: .now),
              !refusedWindows.contains(open.sourceItemID), isFresh
        else { return }
        window = open
    }

    /// Where a place no list knows would be: where the photo was taken.
    var spot: Coordinate? { fix?.coordinate ?? (isFresh ? app?.locator.lastKnown : nil) }

    /// The city search looks in: the place's, the fix's, or the map's.
    var city: City {
        place?.city ?? fix.flatMap { City.containing($0.coordinate) } ?? app?.locator.lastKnown.flatMap(City.containing) ?? app?.chosenCity ?? .chennai
    }

    /// The town picked for the map, while nothing says that the user is anywhere else.
    var town: Town? { place == nil && spot == nil ? app?.chosenTown : nil }

    private func loadUsual() async {
        guard let place, let app, let journal = await journal else {
            usual = []
            back = nil
            wish = nil
            asksKind = false
            return
        }
        let isNewToJournal = (try? await journal.place(place.id)) == nil
        let found = (try? await journal.placePage(place.id))?.usual ?? []
        let since = try? await journal.backAgain(at: place.id, on: kind == .demo ? app.now : takenAt ?? .now, leavingOut: visit?.id, calendar: app.calendar)
        // Friends belong to the ledger on screen.
        let wanted = kind == app.ledger ? await app.social.wantedDish(at: place) : nil
        guard self.place?.id == place.id else { return }
        asksKind = isNewToJournal && place.origin == .apple && self.found.contains(place.id)
        wishedBy = wanted?.friend
        // Had already: then nothing is left of the wish.
        let isNew = wanted.map { wanted in !found.contains { $0.caseInsensitiveCompare(wanted.dish) == .orderedSame } } ?? false
        usual = (isNew ? [wanted?.dish].compactMap(\.self) : []) + found
        back = since
        wish = isNew ? wanted.map { "You wanted \($0.friend)’s \($0.dish.prefix(1).lowercased() + $0.dish.dropFirst())" } : nil
    }

    /// Who was there before, and who this visit has already.
    private func loadCompany() async {
        guard let journal = await journal else { return }
        knownCompany = ((try? await journal.companions()) ?? []).map(\.name)
        if let visit, company.isEmpty { company = ((try? await journal.companions(at: visit.id)) ?? []).map(\.name) }
    }

    /// What the payment behind the window adds to spending, when the ledger is
    /// open and knows it. Read from the ledger and shown; never written anywhere.
    private func loadAmount() async {
        guard let window, kind == .personal, let ledger = app?.personalStore else { return }
        guard let entryID = try? await ledger.entry(holdingSourceItem: window.sourceItemID) else { return }
        let paid = try? await ledger.spending(on: entryID).besideAPhoto
        if self.window == window { amount = paid }
    }

    /// The amount, for whoever wants amounts outside Money.
    var shownAmount: String? { app?.showsAmountsOutsideMoney == true ? amount : nil }

    // MARK: - Keeping

    /// Adds or removes one of the chips in what was had.
    func toggle(_ dish: String) {
        var parts = note.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let index = parts.firstIndex(where: { $0.caseInsensitiveCompare(dish) == .orderedSame }) {
            parts.remove(at: index)
        } else {
            parts.append(dish)
        }
        note = parts.joined(separator: ", ")
    }

    func has(_ dish: String) -> Bool {
        note.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(dish) == .orderedSame }
    }

    /// Whether there is anybody to ask about. The sample's friends see the
    /// sample's visits, the user's own friends the user's.
    var offersAudience: Bool { app.map { $0.social.offersAudience && $0.ledger == kind } ?? false }

    /// Who sees the visit when it is kept as it stands.
    var audience: Visit.Audience {
        get {
            if let chosenAudience { return chosenAudience }
            if let visit, visit.isAudienceChosen { return visit.audience }
            return app?.audienceDefaults.audience(at: place?.category) ?? Visit.defaultAudience(at: place?.category)
        }
        set { chosenAudience = newValue }
    }

    /// Said once, before anything is kept, and only where somebody else would see it.
    var showsBillLine: Bool { mentionsBill && offersAudience && audience != .onlyMe }

    /// Makes a visit of the photo, at once: where it was may still be on its way
    /// or for the user to say, and comes after.
    func keep() async {
        guard stage == .look, !isKeeping, let shot, let app else { return }
        isKeeping = true
        let moment = BorrowedMoment()
        defer { moment.end() }
        // Where the shutter was pressed belongs to the photo, and is a moment away at most.
        await fixing?.value
        // So is a place that is nearly found. Longer than that nobody waits for it here.
        let patience = ContinuousClock.now + .milliseconds(700)
        while isFinding, ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(50)) }
        adoptWindow()
        do {
            let journal = try await app.openJournal().store(for: kind)
            await checkWindow(in: journal)
            do {
                kept = try await write(shot, to: journal, of: app)
            } catch JournalError.visitNotFound where visit != nil {
                // Deleted meanwhile, or of a day that is over. The photo is a visit of its own.
                visit = nil
                kept = try await write(shot, to: journal, of: app)
            }
            if showsBillLine { model?.hasShownBillLine = true }
            drafts?.remove()
            if kept?.placeID == nil {
                await askWhere(app)
            } else {
                finding?.cancel()
                isFinding = false
                await finish(in: journal, of: app)
                isKeeping = false
            }
        } catch {
            isKeeping = false
            keepProblem = Self.isFull(error) ? .full : .other
        }
    }

    /// The two files, then the row that names them.
    private func write(_ shot: CameraShot, to journal: JournalStore, of app: AppModel) async throws -> Visit {
        let written = try await app.moments.write(shot.data)
        do {
            var placeID: Place.ID?
            if let place { placeID = try await enter(place, in: journal) }
            let moment = Moment(
                fileName: written.fileName, thumbName: written.thumbName, pixelWidth: written.pixelWidth, pixelHeight: written.pixelHeight,
                byteCount: written.byteCount, sha256: written.sha256, takenAt: shot.takenAt, lens: shot.lens,
                coordinate: fix?.coordinate, accuracy: fix?.accuracy
            )
            // The sample lives in its own time.
            let startedAt = kind == .demo ? app.now : shot.takenAt
            // "I was here" was said a moment ago: this is its photo. After a tap, the photo goes with the payment.
            if visit == nil, window == nil, let placeID, let said = try await journal.addedByHand(at: placeID, around: startedAt, calendar: app.calendar) {
                if note.isEmpty { note = said.note }
                if company.isEmpty { company = try await journal.companions(at: said.id).map(\.name) }
                visit = said
            }
            if let visit {
                // First who sees it: with its photo on it a visit is ready to go to friends.
                if let chosenAudience { try await journal.setAudience(chosenAudience, for: visit.id, now: startedAt) }
                return try await journal.addPhoto(
                    moment, to: visit.id, at: placeID, note: note, with: company, isRetake: visit.moment != nil, calendar: app.calendar, now: startedAt
                )
            }
            return try await journal.addVisit(
                at: placeID, startedAt: startedAt, note: note, origin: .photo, audience: chosenAudience, moment: moment, window: window?.sourceItemID,
                with: company, now: startedAt
            )
        } catch {
            // No row names them, so the files go again.
            try? await app.moments.remove([written.fileName, written.thumbName])
            throw error
        }
    }

    /// Puts the place into the journal, and holds the user's answer for this
    /// payment's shop from now on.
    private func enter(_ place: Place, in journal: JournalStore) async throws -> Place.ID {
        var place = place
        // Of a place Apple found nearby, its identifier, its name and the kind the
        // user saw are kept. The spot is the user's own: where the shutter was
        // pressed. A place the journal has already stays where it is.
        if place.origin == .apple, found.contains(place.id), let fix, try await journal.place(place.id) == nil {
            place.coordinate = fix.coordinate
        }
        let id = try await journal.upsertPlace(place).id
        if let shop = window?.merchantKey {
            if choseSelf {
                // What was wrong here isn't offered here again.
                if let suggested, suggested != id, fix != nil { try? await journal.forgetShop(shop, at: suggested) }
                _ = try? await journal.rememberShop(shop, at: id)
            }
            await model?.photographed(shop, in: journal)
        }
        return id
    }

    /// The visit is safe, so this can take its time: the place is still being
    /// found, or the user says it, or leaves it for later.
    private func askWhere(_ app: AppModel) async {
        stage = .place
        isKeeping = false
        await app.captured(in: kind)
        await camera?.stop()
        // Found while the photo was being written.
        if !isFinding, !choseSelf, let place { await settle(place) }
    }

    /// Gives the kept visit its place.
    private func settle(_ place: Place) async {
        guard stage == .place, !isClosed, !isKeeping, let app, let kept else { return }
        isKeeping = true
        defer { isKeeping = false }
        self.place = place
        do {
            let journal = try await app.openJournal().store(for: kind)
            self.kept = try await journal.setPlace(enter(place, in: journal), for: kept.id, now: kind == .demo ? app.now : .now)
            if kind == .personal { await app.keepJournal() }
            await finish(in: journal, of: app)
        } catch {
            self.place = nil
            choseSelf = false
            app.captureFailed("The photo is kept, but not where it was. Try again.")
        }
    }

    /// Says what the visit earned, or closes.
    private func finish(in journal: JournalStore, of app: AppModel) async {
        guard let kept, let placeID = kept.placeID else { return }
        // Where the visit was before the photo, its stamp was earned without it.
        if visit?.placeID == nil { stamps = ((try? await journal.stampsEarned(by: kept.id)) ?? []).map(\.kind) }
        // Taken again it is still the first, and that was celebrated.
        if kind == .personal, visit?.moment == nil { isFirstEver = ((try? await journal.visits()) ?? []).count(where: { $0.moment != nil }) == 1 }
        if !stamps.isEmpty {
            if let wishedBy {
                fact = "You went where \(wishedBy) did"
            } else if let area = try? await journal.areaFirstSeen(by: kept.id, catalogue: app.catalogue) {
                fact = "First time in \(area)"
            } else {
                // The place on the visit, which may have been chosen after the look.
                fact = try? await journal.backAgain(at: placeID, on: kept.startedAt, leavingOut: kept.id, calendar: app.calendar)
            }
        }
        if stage != .place { await app.captured(in: kind) }
        // Closed meanwhile: there is nothing to show it on, and maybe another camera by now.
        guard !isClosed else { return app.journalChanged() }
        guard !stamps.isEmpty || isFirstEver else { return close() }
        art = await stampArt(for: kept, in: journal, of: app)
        offer = kind == .personal ? await model?.offer() : nil
        stage = .stamp
        await camera?.stop()
    }

    private func stampArt(for kept: Visit, in journal: JournalStore, of app: AppModel) async -> StampArt {
        guard stamps.first != .regular else { return .regular }
        guard let place else { return .first }
        await app.loadAtlas()
        guard let town = app.atlas.town(at: place.coordinate), let visits = try? await journal.visits(), let places = try? await journal.places()
        else { return StampArt(place.category) }
        let before = Set(visits.filter { $0.id != kept.id }.compactMap(\.placeID))
        let isNewTown = !places.contains { before.contains($0.id) && app.atlas.town(at: $0.coordinate)?.id == town.id }
        return isNewTown ? StampArt(town.id) : StampArt(place.category)
    }

    /// Who sees the visit that was kept, where there is anybody to ask about.
    var keptAudience: Visit.Audience? { offersAudience ? kept?.audience : nil }

    /// The way out for a photo that can't be kept here.
    func saveToPhotos() async {
        guard let shot, let app else { return }
        do {
            try await PhotosApp.add(shot.data, takenAt: shot.takenAt)
            wasSavedToPhotos = true
        } catch {
            app.captureFailed(PhotosApp.words(for: error, saving: "photo"))
        }
    }

    private static func isFull(_ error: any Error) -> Bool {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return true }
        let left = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return left.map { $0 < 20_000_000 } ?? false
    }

    // MARK: - Debug

    #if DEBUG
    /// Puts the screen in the state a launch argument asked for. Returns
    /// whether it did, in which case nothing else is looked up.
    private func applyDebug() async -> Bool {
        guard let debug, let app, let journal = await journal else { return false }
        let own = (try? await journal.places()) ?? []
        let named = own.first { $0.name.localizedCaseInsensitiveCompare(debug.placeName ?? "") == .orderedSame }
        if debug.namesPlace { place = named ?? own.first ?? app.catalogue.places.first?.place(now: .now) }
        amount = debug.amount
        await loadCompany()
        if place != nil { await loadUsual() }
        // `take` looks the place up again only when it isn't known.
        if let words = CaptureDebug.back { back = words }
        guard debug.takes else { return true }
        // Straight to the look step, without the search for a place.
        choseSelf = true
        await take()
        mentionsBill = debug.saysBill
        if debug.offersChoices {
            place = nil
            usual = []
            let around = named?.coordinate ?? app.locator.lastKnown ?? City.chennai.centre
            choices = app.catalogue.nearest(to: around, within: 4_000, limit: 3).map { $0.place(now: .now) }
            choseSelf = false
        }
        if let stamp = debug.stamp, place != nil {
            stamps = [stamp]
            art = stamp == .regular ? .regular : place.map { StampArt($0.category) } ?? .first
            fact = UserDefaults.standard.string(forKey: "captureFact") ?? CaptureDebug.back
            isFirstEver = UserDefaults.standard.bool(forKey: "captureFirst")
            offer = isFirstEver ? .reminder : nil
            stage = .stamp
        }
        return true
    }
    #endif
}

#if DEBUG
/// Debug launch arguments that open one capture state directly, for
/// screenshots and tests: `-captureState camera`, `window`, `look`, `choices`,
/// `stamp`, `regular`, `strip`, `notice`, `hearing` (what tells Daijin of a payment) or `unheard`
/// (the card on the map while nothing does), with `-capturePlace "Kaapi Kadai"` for the
/// place it is about, `-capturePhoto cappuccino` for the picture and
/// `-captureFact "First time in Indiranagar"` for the line under a stamp, and
/// `-captureBack "Back after 8 months"` for the one on the look step and the stamp.
/// `-captureFirst YES` has the stamp be the one for the first photo ever.
enum CaptureDebug {
    struct Preset {
        var hasWindow = false
        var namesPlace = false
        var placeName: String?
        var takes = false
        var offersChoices = false
        var stamp: Stamp.Kind?
        var amount: String?
        /// As at the first photo ever.
        var saysBill = false
    }

    /// Applied once, to the first screen of a launch.
    static var isSpent = false

    static var state: String? { UserDefaults.standard.string(forKey: "captureState") }
    static var back: String? { UserDefaults.standard.string(forKey: "captureBack") }

    static var preset: Preset? {
        let place = UserDefaults.standard.string(forKey: "capturePlace")
        switch state {
        case "camera": return Preset()
        case "window": return Preset(hasWindow: true, namesPlace: true, placeName: place)
        case "look": return Preset(hasWindow: true, namesPlace: true, placeName: place, takes: true, amount: "₹240", saysBill: true)
        case "choices": return Preset(placeName: place, takes: true, offersChoices: true)
        case "stamp": return Preset(namesPlace: true, placeName: place, takes: true, stamp: .firstVisit)
        case "regular": return Preset(namesPlace: true, placeName: place, takes: true, stamp: .regular)
        default: return nil
        }
    }

    /// A made-up window with most of its half hour left.
    static var window: CaptureWindow { CaptureWindow(sourceItemID: "debug-window", openedAt: .now - 6.4 * 60) }
}

extension CaptureModel {
    /// Opens the state a launch argument asked for, once the app is ready.
    func applyDebug() {
        guard !CaptureDebug.isSpent, let app, app.phase == .ready else { return }
        CaptureDebug.isSpent = true
        if CaptureDebug.state == "notice" {
            // As if "Take your photo" were tapped while something else is open.
            Task {
                try? await Task.sleep(for: .seconds(6))
                openFromNotice(nil)
            }
            return
        }
        if CaptureDebug.state == "strip" {
            debugWindow = CaptureDebug.window
            return
        }
        if CaptureDebug.state == "hearing" { return app.hearingAsk = HearingAsk() }
        if CaptureDebug.state == "unheard" { return debugMissesSource = true }
        guard let preset = CaptureDebug.preset else { return }
        let session = CaptureSession(model: self, app: app, kind: app.ledger, window: preset.hasWindow ? CaptureDebug.window : nil)
        session.debug = preset
        open(session, isAnimated: false)
    }
}
#endif
