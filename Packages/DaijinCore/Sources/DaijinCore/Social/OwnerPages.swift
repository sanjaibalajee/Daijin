import Foundation

/// The pages whoever publishes this build answers with: a privacy policy, the
/// terms, and an address for help. Each is there only when the build was given
/// one, so nothing in the app leads nowhere.
public struct OwnerPages: Hashable, Sendable {
    public var policy: URL?
    public var terms: URL?
    /// Opens a new email.
    public var support: URL?

    public var isEmpty: Bool { policy == nil && terms == nil && support == nil }

    /// - Parameters: As they stand in the build's settings: a page without
    ///   "https://", which a settings file would take for a comment, and a bare
    ///   email address.
    public init(policy: String?, terms: String?, support: String?) {
        self.policy = Self.page(policy)
        self.terms = Self.page(terms)
        self.support = Self.mail(support)
    }

    private static func page(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespaces),
              text.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+(\/[A-Za-z0-9\/._~%-]*)?/) != nil
        else { return nil }
        return URL(string: "https://" + text)
    }

    private static func mail(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespaces),
              text.wholeMatch(of: /[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/) != nil
        else { return nil }
        return URL(string: "mailto:" + text)
    }
}
