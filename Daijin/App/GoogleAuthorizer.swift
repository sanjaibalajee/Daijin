import DaijinCore
import GoogleSignIn
import os
import UIKit

/// Google's sign-in, asking for one thing: reading mail.
///
/// The SDK keeps the credentials in the Keychain. Nothing here stores, prints
/// or passes on a token except to the one request that needs it.
@MainActor
final class GoogleAuthorizer: GmailAuthorizing {
    static let readMail = "https://www.googleapis.com/auth/gmail.readonly"

    /// `nil` when this build has no OAuth client ID.
    init?(bundle: Bundle = .main) {
        guard
            let clientID = bundle.object(forInfoDictionaryKey: "GIDClientID") as? String,
            clientID.hasSuffix(".apps.googleusercontent.com"), !clientID.hasPrefix(".")
        else { return nil }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
    }

    func connect(expecting expected: GmailAccount?) async throws -> GmailAccount {
        guard let presenter = Self.frontmostController else { throw GmailError.unexpected }
        let user: GIDGoogleUser
        do {
            user = try await GIDSignIn.sharedInstance.signIn(
                withPresenting: presenter, hint: expected?.email, additionalScopes: [Self.readMail]
            ).user
        } catch {
            throw Self.translated(error)
        }
        guard let id = user.userID, let email = user.profile?.email else {
            GIDSignIn.sharedInstance.signOut()
            throw GmailError.unexpected
        }
        // Someone else's mail must not flow into this ledger.
        if let expected, expected.id != id {
            await giveBack()
            throw GmailError.wrongAccount
        }
        // Google's consent has a tick box, so signing in doesn't mean reading.
        guard Self.canReadMail(user) else {
            await giveBack()
            throw GmailError.accessMissing
        }
        return GmailAccount(id: id, email: email)
    }

    func accessToken(for accountID: String) async throws -> String {
        do {
            let current = GIDSignIn.sharedInstance.currentUser
            let user = if let current { current } else { try await GIDSignIn.sharedInstance.restorePreviousSignIn() }
            guard user.userID == accountID else { throw GmailError.wrongAccount }
            guard Self.canReadMail(user) else { throw GmailError.accessMissing }
            return try await user.refreshTokensIfNeeded().accessToken.tokenString
        } catch {
            throw Self.translated(error)
        }
    }

    func revoke() async throws {
        defer { GIDSignIn.sharedInstance.signOut() }
        do {
            if GIDSignIn.sharedInstance.currentUser == nil {
                try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            }
            try await GIDSignIn.sharedInstance.disconnect()
        } catch {
            let problem = Self.translated(error)
            // Access that already ended needs no revoking.
            if (problem as? GmailError) != .accessExpired { throw problem }
        }
    }

    /// Returns a permission that won't be used.
    private func giveBack() async {
        try? await GIDSignIn.sharedInstance.disconnect()
        GIDSignIn.sharedInstance.signOut()
    }

    private static func canReadMail(_ user: GIDGoogleUser) -> Bool {
        user.grantedScopes?.contains(readMail) == true
    }

    /// Reduces an SDK error to its remedy. The original can carry account
    /// details, so it goes no further.
    private static func translated(_ error: any Error) -> any Error {
        if error is GmailError || error is CancellationError { return error }
        var next: NSError? = error as NSError
        while let error = next {
            switch (error.domain, error.code) {
            case (kGIDSignInErrorDomain, GIDSignInError.canceled.rawValue): return CancellationError()
            case (kGIDSignInErrorDomain, GIDSignInError.hasNoAuthInKeychain.rawValue),
                 (kGIDSignInErrorDomain, GIDSignInError.refreshTokenExpired.rawValue),
                 // AppAuth's "invalid_grant": revoked or timed out.
                 ("org.openid.appauth.oauth_token", -10):
                return GmailError.accessExpired
            case (NSURLErrorDomain, _), ("org.openid.appauth.general", -5): return GmailError.offline
            default: next = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        let code = error as NSError
        Logger(subsystem: "Daijin", category: "Gmail")
            .error("Google sign-in failed: \(code.domain, privacy: .public) \(code.code, privacy: .public)")
        return GmailError.unexpected
    }

    private static var frontmostController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var controller = scene?.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed { controller = presented }
        return controller
    }
}
