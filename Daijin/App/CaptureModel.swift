import DaijinCore
import Foundation
import Observation
import SwiftUI
import UIKit

/// Capture as the rest of the app sees it: the half hour after a payment (the
/// strip, the Lock Screen and the optional reminder), and the camera screen
/// while it is up.
///
/// A window belongs to the user's own journal. It is opened by an automation,
/// possibly on a locked iPhone, so nothing here needs the ledger.
@Observable
final class CaptureModel {
    /// The newest window still waiting for its photo.
    private(set) var window: CaptureWindow?
    /// A made-up window, for looking at the strip in a debug build.
    var debugWindow: CaptureWindow?
    /// The camera screen. `nil` while it is closed.
    var session: CaptureSession? {
        didSet { if (session == nil) != (oldValue == nil) { CaptureOrientation.isHeld = session != nil } }
    }
    /// "Take your photo" as a notification. Off until the user turns it on.
    private(set) var reminderIsOn: Bool
    /// iOS doesn't let Daijin notify, although the user wants it to.
    private(set) var reminderIsBlocked = false
    private(set) var isChangingReminder = false
    /// The reminder is on and nothing tells Daijin of a payment. Not once that was put away.
    private var missesSource = false
    /// A made-up one, for looking at the card in a debug build.
    var debugMissesSource = false

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored let nearby: any NearbyPlaces
    @ObservationIgnored private lazy var camera: any CameraService = cameraChoice.make()
    @ObservationIgnored private lazy var sampleCamera: any CameraService = ScriptedCamera()
    @ObservationIgnored private let cameraChoice: CameraChoice
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let prompts: any CapturePrompts
    @ObservationIgnored private var expiry: Task<Void, Never>?
    /// The photo notice was tapped while something half typed was open.
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// The photo that was taken and not kept yet, on disk.
    @ObservationIgnored private(set) lazy var drafts = app.map {
        DraftShelf(journalDirectory: $0.moments.directory.deletingLastPathComponent())
    }
    /// Whether this launch has looked for a photo that Daijin was closed over.
    @ObservationIgnored private var hasLookedForDraft = false
    /// The half hour may stand on the Lock Screen. Not in tests.
    @ObservationIgnored private let usesLockScreen: Bool

    private static let reminderKey = "captureReminder"
    private static let offeredKey = "captureReminderOffered"
    private static let billLineKey = "captureBillLineShown"
    private static let askedKey = "captureAsked"
    private static let notNowKey = "captureNotNow"
    private static let onLockScreenKey = "captureOnLockScreen"
    private static let putAwayKey = "captureMissingSourcePutAway"

    init(
        defaults: UserDefaults, camera: CameraChoice, nearby: any NearbyPlaces, prompts: any CapturePrompts = NotificationCapturePrompts(),
        usesLockScreen: Bool = false
    ) {
        self.defaults = defaults
        self.nearby = nearby
        self.prompts = prompts
        self.usesLockScreen = usesLockScreen
        cameraChoice = camera
        reminderIsOn = defaults.bool(forKey: Self.reminderKey)
    }

    // MARK: - The window

    /// The window the strip is about. The sample is no place for a real payment.
    var strip: CaptureWindow? {
        if let debugWindow { return debugWindow }
        guard let app, !app.isDemo, app.phase == .ready else { return nil }
        return window
    }

    /// Reads which window is open, and sees to it that the strip goes when its
    /// time is up.
    func refresh() async {
        guard let app, let journal = try? await app.openJournal().personal else { return }
        var open = (try? await journal.openWindows(at: .now)) ?? []
        while let first = open.first, await hasPhoto(first.sourceItemID, in: journal) {
            try? await journal.closeWindow(first.sourceItemID)
            open.removeFirst()
        }
        let newest = open.first
        if window != newest { window = newest }
        expiry?.cancel()
        await showOnLockScreen(newest, from: journal)
        if let newest {
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(1, newest.remaining(at: .now) + 0.5)))
                if !Task.isCancelled { await self?.refresh() }
            }
        } else {
            prompts.clearDelivered()
        }
        await followSources()
        await reopenDraft()
    }

    /// The user doesn't want to take this photo.
    func dismissWindow() async {
        if debugWindow != nil {
            debugWindow = nil
            return
        }
        if let window { await notNow(window.sourceItemID) }
    }

    /// The same from the notification or the Lock Screen, for the payment it was
    /// about. A shop that was never photographed and is told so a second time
    /// isn't asked about again, until the user takes that back in Settings.
    func notNow(_ windowID: String) async {
        guard let app, let journal = try? await app.openJournal().personal, let window = try? await journal.window(windowID) else { return }
        prompts.clearDelivered()
        if let shop = window.merchantKey, window.isOpen(at: .now), (try? await journal.isShopRemembered(shop)) == false {
            let times = (timesNotNow[shop] ?? 0) + 1
            if times >= 2, (try? await journal.neverAsk(at: shop.capitalized)) == true {
                timesNotNow[shop] = nil
            } else {
                timesNotNow[shop] = times
            }
        }
        try? await journal.closeWindow(windowID)
        await refresh()
    }

    /// "Not a place to eat": this shop is never asked about again.
    func neverAsk(after windowID: String) async {
        guard let app, let journal = try? await app.openJournal().personal, let window = try? await journal.window(windowID) else { return }
        prompts.clearDelivered()
        if let shop = window.merchantKey { _ = try? await journal.neverAsk(at: shop.capitalized) }
        try? await journal.closeWindow(windowID)
        await refresh()
    }

    /// A photo was taken after paying at this shop, the best sign that it is a place to eat.
    func photographed(_ shop: String, in journal: JournalStore) async {
        timesNotNow[shop] = nil
        try? await journal.askAgain(at: shop)
    }

    /// How often each shop was told "Not now".
    private var timesNotNow: [String: Int] {
        get { defaults.dictionary(forKey: Self.notNowKey) as? [String: Int] ?? [:] }
        set { if newValue.isEmpty { defaults.removeObject(forKey: Self.notNowKey) } else { defaults.set(newValue, forKey: Self.notNowKey) } }
    }

    /// Puts a window on the Lock Screen, once: swiped away there, it stays away.
    /// Without a window whatever stands there goes.
    private func showOnLockScreen(_ window: CaptureWindow?, from journal: JournalStore) async {
        guard usesLockScreen else { return }
        guard let window else { return await PhotoWaitActivity.end() }
        guard defaults.string(forKey: Self.onLockScreenKey) != window.sourceItemID else { return }
        defaults.set(window.sourceItemID, forKey: Self.onLockScreenKey)
        var name = window.merchantKey?.capitalized
        // By the name the user knows it under, where the shop is one place.
        if let shop = window.merchantKey, let places = try? await journal.rememberedShops().places(for: shop), places.count == 1,
           let place = try? await journal.place(places[0]) { name = place.name }
        // iOS may refuse while the app is away. Then it is tried again once it is in front.
        if await !PhotoWaitActivity.begin(for: window, at: name), defaults.string(forKey: Self.onLockScreenKey) == window.sourceItemID {
            defaults.removeObject(forKey: Self.onLockScreenKey)
        }
    }

    /// A tap or a bank's message reported a payment. Opens its window, and
    /// asks for the photo if this is the first word of that payment.
    ///
    /// - Parameter needsRememberedShop: For a bank's message, which may be about
    ///   anything: only a shop the user has placed before, paid at within the
    ///   last half hour by the bank's own clock.
    func paymentReported(
        _ report: CaptureReport, coordinate: Coordinate? = nil, accuracy: Double? = nil, needsRememberedShop: Bool = false
    ) async {
        guard let app, !report.isElsewhere else { return }
        do {
            let journal = try await app.openJournal().personal
            let now = Date.now
            if needsRememberedShop {
                let age = now.timeIntervalSince(report.paidAt)
                guard report.isTimeExact, age < CaptureWindow.length, age > -300,
                      try await journal.isShopRemembered(report.merchantKey)
                else { return }
            }
            let shop = report.merchantKey.isEmpty ? nil : report.merchantKey
            if let shop, try await journal.isQuiet(shop) { return }
            // Photographed first and paid for after: `JournalKeeper` ties the two.
            if try await journal.recentPhoto(near: coordinate, shop: shop, before: report.paidAt) != nil { return }
            if await hasPhoto(report.sourceItemID, in: journal) { return }
            let opening = try await journal.openWindow(report.window(coordinate: coordinate, accuracy: accuracy), now: now)
            if let coordinate {
                try await journal.noteWhere(coordinate, accuracy: accuracy, forWindow: opening.window.sourceItemID)
            }
            guard opening.shouldPrompt else {
                await refresh()
                return
            }
            // The bank's word can come later than the journal pairs reports by
            // itself. The same shop twice in half an hour is asked about once.
            if wasAsked(about: report, now: now) {
                try await journal.closeWindow(opening.window.sourceItemID, now: now)
                await refresh()
                return
            }
            noteAsked(about: report)
            await refresh()
            if reminderIsOn { await prompts.post(for: opening.window.sourceItemID, until: opening.window.closesAt) }
        } catch {
            // The payment is saved either way, and the camera is one tap away.
        }
    }

    /// Shortcuts said where the tap was, a moment after the tap itself.
    func tapWasAt(_ coordinate: Coordinate, accuracy: Double?) async {
        guard let app, let journal = try? await app.openJournal().personal else { return }
        let now = Date.now
        guard let newest = try? await journal.openWindows(at: now).first(where: { now.timeIntervalSince($0.openedAt) < 300 }) else { return }
        _ = try? await journal.noteWhere(coordinate, accuracy: accuracy, forWindow: newest.sourceItemID)
        // Now that it is known where: the photo of this table may be there already.
        if (try? await journal.recentPhoto(near: coordinate, shop: newest.merchantKey, before: newest.openedAt)) != nil {
            try? await journal.closeWindow(newest.sourceItemID)
            prompts.clearDelivered()
        }
        await refresh()
    }

    /// Whether a photo taken before paying already stands for this payment.
    /// `JournalKeeper` has tied the two by now, where it could be sure and the
    /// ledger could be read. Then nobody is asked for a photo they took.
    private func hasPhoto(_ sourceItemID: String, in journal: JournalStore) async -> Bool {
        guard let ledger = app?.personalStore,
              let entryID = try? await ledger.entry(holdingSourceItem: sourceItemID),
              let links = try? await ledger.visitLinks().filter({ $0.entryID == entryID })
        else { return false }
        for link in links {
            if let visit = try? await journal.visit(link.visitID), !visit.isDeleted, visit.moment != nil { return true }
        }
        return false
    }

    private struct Asked: Codable {
        var shop: String
        var at: Date
    }

    private var asked: [Asked] {
        get { (defaults.data(forKey: Self.askedKey)).flatMap { try? JSONDecoder().decode([Asked].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.askedKey) }
    }

    private func wasAsked(about report: CaptureReport, now: Date) -> Bool {
        guard !report.merchantKey.isEmpty else { return false }
        return asked.contains { $0.shop == report.merchantKey && abs(report.paidAt.timeIntervalSince($0.at)) < CaptureWindow.length }
    }

    /// Which shops were asked about is only of use for an hour.
    func forgetOldQuestions() {
        guard defaults.data(forKey: Self.askedKey) != nil else { return }
        let fresh = asked.filter { abs($0.at.timeIntervalSinceNow) < 2 * CaptureWindow.length }
        if fresh.isEmpty { defaults.removeObject(forKey: Self.askedKey) } else { asked = fresh }
    }

    private func noteAsked(about report: CaptureReport) {
        guard !report.merchantKey.isEmpty else { return }
        asked = asked.filter { abs($0.at.timeIntervalSinceNow) < 2 * CaptureWindow.length } + [Asked(shop: report.merchantKey, at: report.paidAt)]
    }

    // MARK: - A photo that wasn't kept

    /// The one on disk, ready to be shown.
    func lastLeft() async -> CaptureSession.Last? {
        guard let found = await drafts?.newest(), let image = await CaptureSession.picture(of: found.photo) else { return nil }
        return CaptureSession.Last(draft: found.draft, photo: found.photo, image: image)
    }

    /// Daijin was closed while a photo was being looked at, by iOS or by itself.
    /// It is on screen again, once after a launch and over nothing else.
    private func reopenDraft() async {
        guard !hasLookedForDraft, let app, app.phase == .ready, app.ledger == .personal, UIApplication.shared.applicationState == .active else { return }
        hasLookedForDraft = true
        guard session == nil, FrontScreen.covered == nil, let last = await lastLeft(), !last.draft.wasLeft else { return }
        var visit: Visit?
        if let id = last.draft.visit { visit = try? await app.openJournal().personal.visit(id) }
        guard session == nil, FrontScreen.covered == nil else { return }
        let session = CaptureSession(model: self, app: app, kind: .personal, window: nil, visit: visit?.isDeleted == false ? visit : nil)
        session.take(up: last)
        open(session, isAnimated: true)
    }

    // MARK: - The camera

    /// The iPhone's camera for the user's own journal. The sample is no place
    /// for a real photo, so there the app hands back pictures of its own.
    func camera(for kind: LedgerKind) -> any CameraService { kind == .demo ? sampleCamera : camera }

    /// Opens the camera. With a window open, the photo answers it.
    ///
    /// - Parameter isAnimated: `false` when a notification opened the app, so
    ///   that the system's own opening is the only thing that moves.
    func begin(isAnimated: Bool = true) {
        guard session == nil, let app else { return }
        let window = debugWindow == nil ? strip : nil
        open(CaptureSession(model: self, app: app, kind: window == nil ? app.ledger : .personal, window: window), isAnimated: isAnimated)
    }

    /// Opens the camera for a visit of today, for the photo it hasn't got or in
    /// place of the one it has. The photo goes to that visit, whatever payment
    /// has a window open.
    func begin(for visit: Visit, at place: Place?) {
        guard session == nil, let app,
              visit.canStillBePhotographed(on: app.now, calendar: app.calendar) || visit.canStillBeRetaken(on: app.now, calendar: app.calendar)
        else { return }
        let session = CaptureSession(model: self, app: app, kind: app.ledger, window: nil, visit: visit, place: place)
        clearSheets { [weak self] in self?.open(session, isAnimated: true) }
    }

    /// The same as `begin`, from a page inside a sheet.
    func beginFromSheet() {
        clearSheets { [weak self] in self?.begin() }
    }

    /// The camera can't come up over a sheet, so what covers the tabs goes first.
    private func clearSheets(then start: @escaping () -> Void) {
        guard let root = FrontScreen.covered else { return start() }
        root.dismiss(animated: true) { [weak self] in
            if self?.session == nil { start() }
        }
    }

    /// "Take your photo" was tapped. The camera is up before the first frame;
    /// its window is read as soon as the journal is.
    ///
    /// Whatever sheet was left open goes first: the camera can't come up over
    /// one, and the half hour would run out behind it. One with something half
    /// typed in it is not closed. The camera waits until the user is done there.
    func openFromNotice(_ windowID: String?) {
        // Asked for more than half an hour ago, or answered otherwise: nobody expects it any more.
        openOver(in: .personal, awaiting: windowID) { [weak self] in self?.window != nil }
    }

    /// A control, Siri or a shortcut asked for the camera: the same way, for
    /// the ledger the user has open. Two minutes later nobody waits for it.
    func openFromOutside(in kind: LedgerKind) {
        let asked = Date.now
        openOver(in: kind, awaiting: nil) { Date.now.timeIntervalSince(asked) < 120 }
    }

    private func openOver(in kind: LedgerKind, awaiting windowID: String?, while isWanted: @escaping () -> Bool) {
        guard session == nil, let app else { return }
        waiting?.cancel()
        let session = CaptureSession(model: self, app: app, kind: kind, window: kind == .personal ? window : nil, awaiting: windowID)
        guard let root = FrontScreen.covered else { return open(session, isAnimated: false) }
        guard app.social.setup == nil, !FrontScreen.isHeld(root) else {
            waiting = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, isWanted() else { return }
                openOver(in: kind, awaiting: windowID, while: isWanted)
            }
            return
        }
        root.dismiss(animated: false) { [weak self] in
            guard let self, self.session == nil else { return }
            open(session, isAnimated: false)
        }
    }

    func open(_ session: CaptureSession, isAnimated: Bool) {
        guard isAnimated else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { self.session = session }
            return
        }
        self.session = session
    }

    func end() {
        session = nil
    }

    /// A photo was kept. If it answered the window, nothing asks for it any
    /// more. A payment made somewhere else goes on waiting.
    func windowUsed() async {
        let before = window
        await refresh()
        if window != before { prompts.clearDelivered() }
    }

    /// Whether the line about a bill in the photo has been shown. Once is enough.
    var hasShownBillLine: Bool {
        get { defaults.bool(forKey: Self.billLineKey) }
        set { defaults.set(newValue, forKey: Self.billLineKey) }
    }

    // MARK: - The reminder

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        let kept = defaults.bool(forKey: Self.reminderKey)
        if kept != reminderIsOn { reminderIsOn = kept }
    }

    /// Turning it on is when iOS asks about notifications, and not before.
    func setReminder(_ isOn: Bool) async {
        guard !isChangingReminder else { return }
        isChangingReminder = true
        defer { isChangingReminder = false }
        if isOn {
            // Kept also when iOS says no: it starts once iOS lets it.
            reminderIsBlocked = await !prompts.requestPermission()
            reminderIsOn = true
        } else {
            // Whoever switches it off knows of it.
            defaults.set(true, forKey: Self.offeredKey)
            reminderIsOn = false
            reminderIsBlocked = false
            prompts.clearDelivered()
            // Turned on again some day, it says again what is missing.
            defaults.removeObject(forKey: Self.putAwayKey)
        }
        defaults.set(reminderIsOn, forKey: Self.reminderKey)
        await followSources()
    }

    enum Offer {
        case reminder
        /// The reminder is on, and nothing tells Daijin of a payment yet.
        case source
    }

    /// What to offer after a photo. Once, and `nil` for whoever has both.
    func offer() async -> Offer? {
        guard !defaults.bool(forKey: Self.offeredKey) else { return nil }
        guard reminderIsOn else { return .reminder }
        return await hearsNothing() ? .source : nil
    }

    /// Whether no payment would ever set the reminder off.
    func hearsNothing() async -> Bool {
        guard let app, let store = app.personalStore, let sources = try? await app.connectedSources(of: store) else { return false }
        return sources.isEmpty
    }

    /// Whether the map says that the reminder has nothing to set it off. Never about the sample.
    var saysSourceIsMissing: Bool { debugMissesSource || missesSource && app?.isDemo == false }

    /// Looks again whether anything tells Daijin of a payment. Called whenever that may have changed.
    func followSources() async {
        guard reminderIsOn, !defaults.bool(forKey: Self.putAwayKey) else { return missesSource = false }
        missesSource = await hearsNothing()
    }

    /// The user has read it, and doesn't want to hear of it again.
    func putAwayMissingSource() {
        defaults.set(true, forKey: Self.putAwayKey)
        debugMissesSource = false
        missesSource = false
        reminderOffered()
    }

    /// It was offered. Settings has it from now on.
    func reminderOffered() { defaults.set(true, forKey: Self.offeredKey) }

    /// It may have been allowed, or switched off, in the iPhone's settings.
    /// What the user chose here stays.
    func recheckReminder() async {
        let isDenied = await prompts.isDenied()
        reminderIsBlocked = reminderIsOn && isDenied
    }

    /// Erasing everything takes the reminder and what was asked with it.
    func forget() {
        expiry?.cancel()
        waiting?.cancel()
        window = nil
        session = nil
        reminderIsOn = false
        reminderIsBlocked = false
        missesSource = false
        prompts.clearDelivered()
        drafts?.remove()
        if usesLockScreen { Task { await PhotoWaitActivity.end() } }
        for key in [Self.reminderKey, Self.offeredKey, Self.billLineKey, Self.askedKey, Self.notNowKey, Self.onLockScreenKey, Self.putAwayKey] {
            defaults.removeObject(forKey: key)
        }
    }
}
