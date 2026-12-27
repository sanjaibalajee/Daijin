import Foundation

/// What a code held up to the app's own scanner is to Daijin. Anything but an
/// invitation is neither opened nor kept.
public enum ScannedCode: Equatable, Sendable {
    case invite(FriendInvite)
    /// The user's own code.
    case own
    /// A payment, a menu, a web page, another build's invitation.
    case other

    /// - Parameters:
    ///   - host: Where this build's web pages are, as for `FriendInvite`.
    ///   - handle: The user's own, if they have one.
    public init(_ text: String, host: String? = nil, own handle: String = "") {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let invite = FriendInvite(url, host: host) else {
            self = .other
            return
        }
        self = invite.handle == handle.lowercased() ? .own : .invite(invite)
    }
}
