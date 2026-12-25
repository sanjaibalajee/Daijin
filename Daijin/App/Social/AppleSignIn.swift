import AuthenticationServices
import CryptoKit
import DaijinCore
import os
import UIKit

/// Sign in with Apple, asking for nothing: no name and no email address.
/// What comes back says only "this is the same person as last time".
///
/// From a button of the app's own:
///
///     let credential = try await AppleSignIn.credential()
///
/// With SwiftUI's `SignInWithAppleButton`, keep the nonce between its two
/// closures:
///
///     SignInWithAppleButton(.signIn) { nonce = AppleSignIn.prepare($0) }
///         onCompletion: { result in
///             let credential = try? AppleSignIn.credential(from: result.get(), nonce: nonce)
///         }
///
/// Closing Apple's sheet throws `CancellationError`, which is not a failure
/// to tell anyone about.
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    nonisolated enum Failure: LocalizedError {
        /// No Apple Account on this iPhone, a build without the capability,
        /// or Apple said no.
        case unavailable

        var errorDescription: String? { "Sign in with Apple isn’t available right now." }
    }

    // MARK: - The two halves, for SwiftUI's button

    /// Sets a request up to ask for nothing, tied to a number made for this
    /// one try. Returns that number: the server wants it next to the token,
    /// to know the token was made for this request and isn't an old one.
    nonisolated static func prepare(_ request: ASAuthorizationAppleIDRequest) -> String {
        let nonce = Self.nonce()
        request.requestedScopes = []
        // Apple gets only its hash, and puts that into the token.
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        return nonce
    }

    /// What Apple handed back, as the server takes it.
    nonisolated static func credential(from authorization: ASAuthorization, nonce: String) throws -> AppleCredential {
        guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential, let token = apple.identityToken, !token.isEmpty,
              !nonce.isEmpty else { throw Failure.unavailable }
        return AppleCredential(identityToken: token, nonce: nonce, authorizationCode: apple.authorizationCode)
    }

    /// Apple's errors, reduced to "closed" and "didn't work".
    nonisolated static func translated(_ error: any Error) -> any Error {
        if error is CancellationError || error is Failure { return error }
        let code = error as NSError
        if code.domain == ASAuthorizationErrorDomain, code.code == ASAuthorizationError.canceled.rawValue { return CancellationError() }
        Logger(subsystem: "Daijin", category: "Social")
            .error("Sign in with Apple failed: \(code.domain, privacy: .public) \(code.code, privacy: .public)")
        return Failure.unavailable
    }

    // MARK: - In one call

    /// Shows Apple's sheet and waits for the answer.
    static func credential() async throws -> AppleCredential {
        try await AppleSignIn().ask()
    }

    private var waiting: CheckedContinuation<ASAuthorization, any Error>?
    private var controller: ASAuthorizationController?

    private override init() {}

    private func ask() async throws -> AppleCredential {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let nonce = Self.prepare(request)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        defer { self.controller = nil }
        do {
            let authorization = try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                controller.performRequests()
            }
            return try Self.credential(from: authorization, nonce: nonce)
        } catch {
            throw Self.translated(error)
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        waiting?.resume(returning: authorization)
        waiting = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        waiting?.resume(throwing: error)
        waiting = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? ASPresentationAnchor()
    }

    /// Thirty-two bytes from the system's generator, as text.
    private nonisolated static func nonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            bytes = bytes.map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
