import Foundation

/// A photo that could go on a picture to share, and whether the user keeps its
/// visit from friends, or from all but the close ones.
public struct SharePhoto: Identifiable, Hashable, Sendable {
    /// The visit's.
    public var id: Visit.ID
    public var moment: Moment
    public var place: String?
    public var startedAt: Date
    /// The clock where it was, for printing the day. `nil` where that isn't known.
    public var timeZone: TimeZone?
    /// Then it isn't on the picture unless the user puts it there.
    public var isOnlyMe: Bool

    /// `nil` for a visit without a photo.
    public init?(_ visit: Visit, place: String?) {
        guard let moment = visit.moment else { return nil }
        id = visit.id
        self.moment = moment
        self.place = place
        startedAt = visit.startedAt
        timeZone = visit.timeZone
        isOnlyMe = visit.audience != .friends
    }
}

extension JournalRow {
    /// Its photo, for a picture to share.
    public var sharePhoto: SharePhoto? { SharePhoto(visit, place: place?.name) }
}

extension Sequence<SharePhoto> {
    /// Those the user is asked about before they go on a picture.
    public var held: [SharePhoto] { filter(\.isOnlyMe) }

    /// What a picture to share has on it: everything but "Only me", and those of
    /// them the user put back.
    public func shared(puttingBack chosen: Set<Visit.ID> = []) -> [SharePhoto] {
        filter { !$0.isOnlyMe || chosen.contains($0.id) }
    }
}
