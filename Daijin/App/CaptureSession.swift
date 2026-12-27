import DaijinCore
import ImageIO
import Observation
import UIKit

/// One opening of the camera, from the viewfinder to the kept visit.
///
/// The photo is held in memory from the shutter until Keep. Only Keep writes
/// anything: the two files first, then the visit's row.
@Observable
final class CaptureSession: Identifiable {
    enum Stage: Equatable {
        case camera
        /// The look before keeping.
        case look
        /// Kept, and it earned a stamp.
        case stamp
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
    /// The first capture says once that a bill in the photo shows the amount.
    private(set) var showsBillLine = false
    private(set) var isKeeping = false
    /// What keeping the visit earned: the place's first stamp, or its fifth visit's.
    private(set) var stamps: [Stamp.Kind] = []
    /// One more thing worth saying about the visit just kept, such as "First
    /// time in Indiranagar". A line under the stamp, and none without it.
    var fact: String?
    var isSearching = false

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
    @ObservationIgnored private var keptPlace: Place.ID?
    @ObservationIgnored private var didKeep = false
    @ObservationIgnored private var hasPrepared = false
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

    /// Starts the camera, asks where the iPhone is, and reads what is already
    /// known: the window's payment and, where one place is plain, its name.
    func prepare() async {
        guard !hasPrepared, let app else { return }
        hasPrepared = true
        if let awaiting, let found = try? await app.openJournal().personal.window(awaiting), found.isOpen(at: .now) { window = found }
        if window?.isOpen(at: .now) == false { window = nil }
        await startCamera()
        // Closed while it was starting: nothing may start looking for the user now.
        guard !isClosed else { return }
        // Asked after the camera, so the two questions never stack. The
        // sample's photos were taken nowhere, so it doesn't ask.
        if kind == .personal, app.locator.access == .unknown { app.locator.ask() }
        app.locator.startFixing()
        #if DEBUG
        if await applyDebug() { return }
        #endif
        await loadCompany()
        await loadAmount()
        if visit != nil, place != nil { await loadUsual() }
        await findEarly()
    }

    private func startCamera() async {
        guard let camera else { return }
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

    /// The app is in front again, or the user asked for another try. iOS may
    /// have taken the camera away meanwhile, or handed it back. Nothing happens
    /// to one that is running.
    func resumeCamera() async {
        guard hasPrepared, stage == .camera, cameraState != .starting, !isTaking else { return }
        await startCamera()
    }

    /// The user answered the location question while the camera was open.
    func locationAllowed() {
        if !isClosed { app?.locator.startFixing() }
    }

    /// Closes the camera screen. A kept visit lands on the map as it goes.
    func close() {
        isClosed = true
        finding?.cancel()
        fixing?.cancel()
        app?.locator.stopFixing()
        let camera = camera
        model?.end()
        Task { [weak model, kind] in
            if model?.session?.kind != kind { await camera?.stop() }
        }
        guard didKeep, let app, kind == app.ledger else { return }
        if let keptPlace {
            app.tab = .map
            app.visitAdded(at: keptPlace)
        } else {
            app.journalChanged()
        }
    }

    /// How long the window still runs. Zero without one.
    func remaining(at moment: Date) -> TimeInterval { window?.remaining(at: moment) ?? 0 }

    // MARK: - The camera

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
            if !model.hasShownBillLine {
                showsBillLine = true
                model.hasShownBillLine = true
            }
            stage = .look
            adoptWindow()
            findPlace()
            // The ledger may not have been open yet when the camera was.
            if amount == nil { Task { await loadAmount() } }
        } catch {
            app?.captureFailed("The photo wasn’t taken. Try again.")
        }
    }

    func retake() {
        guard stage == .look, !isKeeping else { return }
        finding?.cancel()
        fixing?.cancel()
        fix = nil
        isFinding = false
        // The picture stays with the screen that is fading away. Nothing can keep it any more.
        shot = nil
        stage = .camera
        Task { await resumeCamera() }
    }

    /// The photo for the screen, upright and no larger than it is shown.
    private nonisolated static func picture(of data: Data) async -> UIImage? {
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
        let found = await PlaceFinder.find(fix: fix, shopKey: window?.merchantKey, journal: journal, catalogue: app.catalogue, nearby: NoNearbyPlaces())
        guard stage == .camera, !choseSelf, let winner = found.winner else { return }
        place = winner
        await loadUsual()
    }

    /// At the shutter: a fix, everything nearby, and the matcher's answer.
    private func findPlace() {
        guard let app, let model else { return }
        fixing?.cancel()
        let fixing = Task {
            // Where the shutter was pressed. Failing that, where Shortcuts said the tap was.
            let taken = await app.locator.fix() ?? window?.fix
            if !Task.isCancelled { fix = taken }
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
            let found = await PlaceFinder.find(fix: fix, shopKey: window?.merchantKey, journal: journal, catalogue: app.catalogue, nearby: model.nearby)
            guard !Task.isCancelled else { return }
            self.found = Set(([found.winner].compactMap(\.self) + found.choices).map(\.id))
            if !choseSelf {
                place = found.winner
                choices = found.choices
                suggested = found.winner?.id
            }
            isFinding = false
            await loadUsual()
        }
    }

    /// The user said where this is: one of the choices, or a place from search.
    ///
    /// - Parameter isPlaced: Its spot was set by the user or known before, so
    ///   the photo's own doesn't take its place.
    func choose(_ chosen: Place, isPlaced: Bool = false) {
        if isPlaced { found.remove(chosen.id) }
        finding?.cancel()
        isFinding = false
        place = chosen
        choseSelf = true
        isSearching = false
        Task { await loadUsual() }
    }

    /// Lets the user pick again.
    func clearPlace() {
        guard !isKeeping else { return }
        place = nil
        usual = []
        back = nil
        wish = nil
    }

    /// A payment made while the camera was open: the photo answers it after all.
    private func adoptWindow() {
        guard visit == nil, window == nil, kind == .personal, let open = model?.window, open.isOpen(at: .now) else { return }
        window = open
    }

    /// Where a place no list knows would be: where the photo was taken.
    var spot: Coordinate? { fix?.coordinate ?? app?.locator.lastKnown }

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
            return
        }
        let found = (try? await journal.placePage(place.id))?.usual ?? []
        let since = try? await journal.backAgain(at: place.id, on: kind == .demo ? app.now : takenAt ?? .now, leavingOut: visit?.id, calendar: app.calendar)
        // Friends belong to the ledger on screen.
        let wanted = kind == app.ledger ? await app.social.wantedDish(at: place) : nil
        guard self.place?.id == place.id else { return }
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
        if let visit { company = ((try? await journal.companions(at: visit.id)) ?? []).map(\.name) }
    }

    /// What the payment behind the window adds to spending, when the ledger is
    /// open and knows it. Read from the ledger and shown; never written anywhere.
    private func loadAmount() async {
        guard let window, kind == .personal, let ledger = app?.personalStore else { return }
        guard let entryID = try? await ledger.entry(holdingSourceItem: window.sourceItemID) else { return }
        amount = try? await ledger.spending(on: entryID).besideAPhoto
    }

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

    /// Writes the photo, then the visit. Nothing was saved before this.
    func keep() async {
        guard stage == .look, !isKeeping, let shot, let app else { return }
        isKeeping = true
        defer { isKeeping = false }
        // The place is still being worked out: a moment more.
        let wasFinding = isFinding
        await finding?.value
        await fixing?.value
        adoptWindow()
        // It isn't clear after all, so the choices come first. The next Keep
        // keeps the visit with or without one of them.
        if wasFinding, place == nil, !choices.isEmpty { return }
        do {
            guard let journal = await journal else { throw CameraProblem.unavailable }
            let written = try await app.moments.write(shot.data)
            let visit: Visit
            do {
                var placeID: Place.ID?
                if var place {
                    // Of a place Apple found nearby, only the identifier and the name
                    // are kept. The spot is the user's own: where the shutter was
                    // pressed. A place the journal has already stays where it is.
                    if place.origin == .apple, found.contains(place.id), let fix, try await journal.place(place.id) == nil {
                        place.coordinate = fix.coordinate
                    }
                    placeID = try await journal.upsertPlace(place).id
                }
                let moment = Moment(
                    fileName: written.fileName, thumbName: written.thumbName, pixelWidth: written.pixelWidth, pixelHeight: written.pixelHeight,
                    byteCount: written.byteCount, sha256: written.sha256, takenAt: shot.takenAt, lens: shot.lens,
                    coordinate: fix?.coordinate, accuracy: fix?.accuracy
                )
                // The sample lives in its own time.
                let startedAt = kind == .demo ? app.now : shot.takenAt
                // "I was here" was said a moment ago: this is its photo. After a tap, the photo goes with the payment.
                if self.visit == nil, window == nil, let placeID, let said = try await journal.addedByHand(at: placeID, around: startedAt, calendar: app.calendar) {
                    if note.isEmpty { note = said.note }
                    if company.isEmpty { company = try await journal.companions(at: said.id).map(\.name) }
                    self.visit = said
                }
                if let known = self.visit {
                    // First who sees it: with its photo on it a visit is ready to go to friends.
                    if let chosenAudience { try await journal.setAudience(chosenAudience, for: known.id, now: startedAt) }
                    visit = try await journal.addPhoto(
                        moment, to: known.id, at: placeID, note: note, with: company, isRetake: known.moment != nil, calendar: app.calendar, now: startedAt
                    )
                } else {
                    visit = try await journal.addVisit(
                        at: placeID, startedAt: startedAt, note: note, origin: .photo, audience: chosenAudience, moment: moment, window: window?.sourceItemID,
                        with: company, now: startedAt
                    )
                }
                // The user's answer holds for this shop from now on.
                if choseSelf, let placeID, let shop = window?.merchantKey {
                    // What was wrong here isn't offered here again.
                    if let suggested, suggested != placeID, fix != nil { try? await journal.forgetShop(shop, at: suggested) }
                    _ = try? await journal.rememberShop(shop, at: placeID)
                }
                // A visit that was there already doesn't land on the map again.
                keptPlace = self.visit == nil ? placeID : nil
                didKeep = true
            } catch {
                // No row names them, so the files go again.
                try? await app.moments.remove([written.fileName, written.thumbName])
                throw error
            }
            // Its stamp, if it has one, was earned without the photo.
            stamps = self.visit == nil ? ((try? await journal.stampsEarned(by: visit.id)) ?? []).map(\.kind) : []
            if !stamps.isEmpty, let area = try? await journal.areaFirstSeen(by: visit.id, catalogue: app.catalogue) {
                fact = "First time in \(area)"
            } else if !stamps.isEmpty, let placeID = visit.placeID {
                // The place on the visit, which may have been chosen after the look.
                fact = try? await journal.backAgain(at: placeID, on: visit.startedAt, leavingOut: visit.id, calendar: app.calendar)
            }
            await app.captured(in: kind)
            if stamps.isEmpty {
                close()
            } else {
                stage = .stamp
                await camera?.stop()
            }
        } catch {
            app.captureFailed("The photo couldn’t be saved. Your iPhone may be full. Try Keep again.")
        }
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
        showsBillLine = debug.saysBill
        if debug.offersChoices {
            place = nil
            usual = []
            let around = named?.coordinate ?? app.locator.lastKnown ?? City.chennai.centre
            choices = app.catalogue.nearest(to: around, within: 4_000, limit: 3).map { $0.place(now: .now) }
            choseSelf = false
        }
        if let stamp = debug.stamp, place != nil {
            stamps = [stamp]
            fact = UserDefaults.standard.string(forKey: "captureFact") ?? CaptureDebug.back
            stage = .stamp
        }
        return true
    }
    #endif
}

#if DEBUG
/// Debug launch arguments that open one capture state directly, for
/// screenshots and tests: `-captureState camera`, `window`, `look`, `choices`,
/// `stamp`, `regular`, `strip` or `notice`, with `-capturePlace "Kaapi Kadai"` for the
/// place it is about, `-capturePhoto cappuccino` for the picture and
/// `-captureFact "First time in Indiranagar"` for the line under a stamp, and
/// `-captureBack "Back after 8 months"` for the one on the look step and the stamp.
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
        guard let preset = CaptureDebug.preset else { return }
        let session = CaptureSession(model: self, app: app, kind: app.ledger, window: preset.hasWindow ? CaptureDebug.window : nil)
        session.debug = preset
        open(session, isAnimated: false)
    }
}
#endif
