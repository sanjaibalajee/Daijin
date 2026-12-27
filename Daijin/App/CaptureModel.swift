import DaijinCore
import Foundation
import Observation
import SwiftUI
import UIKit

/// Capture as the rest of the app sees it: the half hour after a payment (the
/// strip and the optional reminder), and the camera screen while it is up.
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
    var session: CaptureSession?
    /// "Take your photo" as a notification. Off until the user turns it on.
    private(set) var reminderIsOn: Bool
    /// iOS doesn't let Daijin notify, although the user wants it to.
    private(set) var reminderIsBlocked = false
    private(set) var isChangingReminder = false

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

    private static let reminderKey = "captureReminder"
    private static let billLineKey = "captureBillLineShown"
    private static let askedKey = "captureAsked"

    init(defaults: UserDefaults, camera: CameraChoice, nearby: any NearbyPlaces, prompts: any CapturePrompts = NotificationCapturePrompts()) {
        self.defaults = defaults
        self.nearby = nearby
        self.prompts = prompts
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
        guard let newest else {
            prompts.clearDelivered()
            return
        }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, newest.remaining(at: .now) + 0.5)))
            if !Task.isCancelled { await self?.refresh() }
        }
    }

    /// The user doesn't want to take this photo.
    func dismissWindow() async {
        if debugWindow != nil {
            debugWindow = nil
            return
        }
        guard let app, let window, let journal = try? await app.openJournal().personal else { return }
        try? await journal.closeWindow(window.sourceItemID)
        await refresh()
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

    /// Opens the camera for a visit of today that has no photo. The photo goes
    /// to that visit, whatever payment has a window open.
    func begin(for visit: Visit, at place: Place?) {
        guard session == nil, let app, visit.canStillBePhotographed(on: app.now, calendar: app.calendar) else { return }
        let session = CaptureSession(model: self, app: app, kind: app.ledger, window: nil, visit: visit, place: place)
        clearSheets { [weak self] in self?.open(session, isAnimated: true) }
    }

    /// The same as `begin`, from a page inside a sheet.
    func beginFromSheet() {
        clearSheets { [weak self] in self?.begin() }
    }

    /// The camera can't come up over a sheet, so what covers the tabs goes first.
    private func clearSheets(then start: @escaping () -> Void) {
        guard let root = Self.coveredRoot else { return start() }
        root.dismiss(animated: true) { [weak self] in
            if self?.session == nil { start() }
        }
    }

    /// The root of the app, while something is presented over it.
    private static var coveredRoot: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.lazy.compactMap { $0.keyWindow?.rootViewController }.first { $0.presentedViewController != nil }
    }

    /// "Take your photo" was tapped. The camera is up before the first frame;
    /// its window is read as soon as the journal is.
    ///
    /// Whatever sheet was left open goes first: the camera can't come up over
    /// one, and the half hour would run out behind it. One with something half
    /// typed in it is not closed. The camera waits until the user is done there.
    func openFromNotice(_ windowID: String?) {
        guard session == nil, let app else { return }
        waiting?.cancel()
        let session = CaptureSession(model: self, app: app, kind: .personal, window: window, awaiting: windowID)
        guard let root = Self.coveredRoot else { return open(session, isAnimated: false) }
        guard app.social.setup == nil, !Self.isHeld(root) else {
            waiting = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                // Asked for more than half an hour ago, or answered otherwise: nobody expects it any more.
                guard let self, self.window != nil else { return }
                openFromNotice(windowID)
            }
            return
        }
        root.dismiss(animated: false) { [weak self] in
            guard let self, self.session == nil else { return }
            open(session, isAnimated: false)
        }
    }

    /// Whether a sheet on screen refuses to be swiped away, as one with
    /// something unsaved in it does.
    private static func isHeld(_ root: UIViewController) -> Bool {
        var front = root.presentedViewController
        while let sheet = front {
            if sheet.isModalInPresentation { return true }
            front = sheet.presentedViewController
        }
        return false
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

    /// The window was answered: nothing asks for it any more.
    func windowUsed() async {
        prompts.clearDelivered()
        await refresh()
    }

    /// Whether the line about a bill in the photo has been shown. Once is enough.
    var hasShownBillLine: Bool {
        get { defaults.bool(forKey: Self.billLineKey) }
        set { defaults.set(newValue, forKey: Self.billLineKey) }
    }

    // MARK: - The reminder

    /// Turning it on is when iOS asks about notifications, and not before.
    func setReminder(_ isOn: Bool) async {
        guard !isChangingReminder else { return }
        isChangingReminder = true
        defer { isChangingReminder = false }
        if isOn {
            let isAllowed = await prompts.requestPermission()
            reminderIsBlocked = !isAllowed
            reminderIsOn = isAllowed
        } else {
            reminderIsOn = false
            reminderIsBlocked = false
            prompts.clearDelivered()
        }
        defaults.set(reminderIsOn, forKey: Self.reminderKey)
    }

    /// It may have been allowed, or switched off, in the iPhone's settings.
    func recheckReminder() async {
        let isDenied = await prompts.isDenied()
        if reminderIsOn, isDenied {
            reminderIsOn = false
            reminderIsBlocked = true
            defaults.set(false, forKey: Self.reminderKey)
        } else if !isDenied {
            reminderIsBlocked = false
        }
    }

    /// Erasing everything takes the reminder and what was asked with it.
    func forget() {
        expiry?.cancel()
        waiting?.cancel()
        window = nil
        session = nil
        reminderIsOn = false
        reminderIsBlocked = false
        prompts.clearDelivered()
        for key in [Self.reminderKey, Self.billLineKey, Self.askedKey] { defaults.removeObject(forKey: key) }
    }
}
