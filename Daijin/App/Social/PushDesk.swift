import DaijinCore
import Foundation
import UIKit
@preconcurrency import UserNotifications

/// Has Apple bring what friends did while Daijin is closed.
///
/// It never asks for anything: only where the user turned friends' notices or one friend's bell on,
/// iOS allows them and somebody is signed in does it get a token, and hands
/// that to the server. A build that isn't signed for pushes gets none, says
/// nothing, and `FriendNotices` goes on looking for itself.
final class PushDesk {
    weak var social: SocialModel?
    private let defaults: UserDefaults
    /// What Apple gave, until the server has it.
    private var token: Data?
    /// Asked Apple since the app started. Once is enough: a new token comes by itself.
    private var hasAsked = false
    private var isWorking = false
    /// Something changed meanwhile.
    private var goesAgain = false

    private static let deviceKey = "social.pushDevice"

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Brings what the server knows in line with what is wanted. Called after
    /// every read, and does nothing when nothing changed.
    func follow() async {
        guard !isWorking else { return goesAgain = true }
        guard let social, social.phase == .ready, let line = social.line, line.kind == .personal, !(line.backend is ScriptedSocial) else { return }
        isWorking = true
        defer {
            isWorking = false
            if goesAgain {
                goesAgain = false
                Task { await follow() }
            }
        }
        if await isWanted() {
            guard !social.isSuspended else { return }
            // Before the token, so nothing the user doesn't want comes in between.
            guard await tell(line) else { return }
            if !hasAsked {
                hasAsked = true
                UIApplication.shared.registerForRemoteNotifications()
            }
            await send()
        } else if (try? await line.store.getsPushes()) == true {
            token = nil
            hasAsked = false
            UIApplication.shared.unregisterForRemoteNotifications()
            // If the server can't be reached this comes round again.
            try? await line.sync.removePushToken()
        }
    }

    /// The switches, the bells and the time zone as the server has them. `false`
    /// when that couldn't even be written down.
    private func tell(_ line: SocialModel.Line) async -> Bool {
        guard let app = social?.app, let notices = social?.notices else { return false }
        let wanted = PushChoices(app.preferences.notices, isOn: notices.isOn, bells: notices.bells, timeZone: TimeZone.current.identifier)
        do {
            if try await line.store.pushChoices() != wanted { try await line.sync.setPushChoices(wanted) }
            return true
        } catch {
            return false
        }
    }

    /// The user wants to hear of friends, or of one, and iOS lets Daijin say it.
    private func isWanted() async -> Bool {
        guard social?.notices.isListening == true else { return false }
        return [.authorized, .provisional, .ephemeral].contains(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    private func send() async {
        guard let token, let line = social?.line, line.kind == .personal else { return }
        let registration = PushRegistration(deviceID: device, token: token, environment: Self.environment)
        // Without a connection it is kept, and goes with the next read.
        guard (try? await line.sync.registerPushToken(registration)) != nil else { return }
        if self.token == token { self.token = nil }
    }

    /// The first token, or a new one in place of an old.
    func took(_ token: Data) {
        guard hasAsked else { return }
        self.token = token
        Task { await follow() }
    }

    /// Apple gives none. When that is because this build isn't signed for it,
    /// an earlier build's token is no good either, and the phone looks for itself again.
    func failed(_ error: any Error) {
        let error = error as NSError
        guard error.domain == NSCocoaErrorDomain, error.code == Self.isNotSigned, let line = social?.line, line.kind == .personal else { return }
        Task { try? await line.sync.removePushToken() }
    }

    /// "No valid aps-environment entitlement."
    private static let isNotSigned = 3000

    /// Signed out, or the account is gone. The server was told by whoever ended
    /// it; should that not have got through, iOS brings nothing any more.
    func stop() {
        token = nil
        hasAsked = false
        guard UIApplication.shared.isRegisteredForRemoteNotifications else { return }
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    /// This install's own made-up name, which says nothing about the iPhone.
    private var device: String {
        if let known = defaults.string(forKey: Self.deviceKey) { return known }
        let new = UUID().uuidString.lowercased()
        defaults.set(new, forKey: Self.deviceKey)
        return new
    }

    private static var environment: PushRegistration.Environment {
        #if targetEnvironment(simulator)
        .sandbox
        #else
        PushRegistration.Environment(provision: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) })
        #endif
    }
}

/// iOS hands a push token to nobody else but the app's delegate.
final class PushDelegate: NSObject, UIApplicationDelegate {
    /// Set as the app starts, before iOS has anything to say.
    static weak var desk: PushDesk?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Self.desk?.took(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Self.desk?.failed(error)
    }
}
