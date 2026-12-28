import Foundation

/// The first photo of a place and the newest, to stand side by side, with
/// those in between for a finger to go through.
public struct FirstAndLatest: Hashable, Sendable {
    /// Closer together than three weeks, two photos say nothing about time.
    public static let apart: TimeInterval = 21 * 86_400

    /// Every visit with a photo, oldest first. Never fewer than two.
    public let visits: [Visit]

    public var first: Visit { visits[0] }
    public var latest: Visit { visits[visits.count - 1] }

    /// - Parameter visits: Those of one place, in any order.
    public init?(_ visits: [Visit]) {
        let seen = visits.filter { !$0.isDeleted && $0.moment != nil }
            .sorted { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
        guard let first = seen.first, let last = seen.last, last.startedAt.timeIntervalSince(first.startedAt) >= Self.apart else { return nil }
        self.visits = seen
    }

    /// Which visit stands beside the first when a finger is this far across the
    /// pair, from 0 to 1. Each visit after the first has an equal part of the way.
    public func index(at share: Double) -> Int {
        guard share.isFinite else { return visits.count - 1 }
        let later = visits.count - 1
        return 1 + min(later - 1, max(0, Int((min(1, max(0, share)) * Double(later)).rounded(.down))))
    }
}
