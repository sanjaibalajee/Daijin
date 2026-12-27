import Foundation

/// What the server is told of `NoticeChoices`, so that it holds to them before
/// it has Apple bring anything. The phone's own choice is the one that counts;
/// this is a copy, sent whenever the two differ.
public struct PushChoices: Codable, Hashable, Sendable {
    /// The kinds that are off.
    public var off: Set<NoticeChoices.Kind>
    /// Friends whose new visits are told also while visits are off.
    public var bells: Set<SocialProfile.ID>
    /// Minutes after midnight. The same twice is no quiet at all.
    public var quietFrom: Int
    public var quietTo: Int
    /// Where the phone is, so the server knows when it is night there.
    public var timeZone: String

    public init(off: Set<NoticeChoices.Kind> = [], bells: Set<SocialProfile.ID> = [], quietFrom: Int = 0, quietTo: Int = 0, timeZone: String = "Asia/Kolkata") {
        self.off = off
        self.bells = bells
        self.quietFrom = min(max(quietFrom, 0), 1_439)
        self.quietTo = min(max(quietTo, 0), 1_439)
        self.timeZone = timeZone
    }

    /// - Parameter isOn: Friends' notices as a whole. Off, every kind is, and
    ///   only a friend's bell still rings.
    public init(_ choices: NoticeChoices, isOn: Bool, bells: Set<SocialProfile.ID>, timeZone: String) {
        self.init(
            off: isOn ? Set(NoticeChoices.Kind.allCases).subtracting(choices.kindsOn) : Set(NoticeChoices.Kind.allCases),
            bells: bells, quietFrom: choices.quiet?.start ?? 0, quietTo: choices.quiet?.end ?? 0, timeZone: timeZone
        )
    }
}
