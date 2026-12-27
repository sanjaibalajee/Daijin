import Foundation

/// What a friend's places and the user's own have to do with each other. In
/// places and never as a score: nobody is a better or a worse match.
public struct InCommon: Hashable, Sendable {
    /// Been more than once is what "goes back to" means.
    public static let returning = 2

    /// Where both have been more than once, the most visited first.
    public var bothGoBack: [FriendPlace]
    /// Where the friend has been and the user never was, the friend's most visited first.
    public var newToMe: [FriendPlace]

    public var isEmpty: Bool { bothGoBack.isEmpty && newToMe.isEmpty }

    /// - Parameter mine: The journal's places. One that is only saved was not been to.
    public init(theirs: [FriendPlace], mine: [MapPin]) {
        var index = PlaceIndex(), visits: [Int: Int] = [:]
        for pin in mine where pin.visitCount > 0 { visits[index.add(PlaceIdentity(pin.place)), default: 0] += pin.visitCount }

        var both: [(place: FriendPlace, count: Int)] = [], new: [FriendPlace] = []
        for place in theirs {
            let own = index.find(PlaceIdentity(place)).flatMap { visits[$0] } ?? 0
            if own == 0 {
                new.append(place)
            } else if own >= Self.returning, place.visitCount >= Self.returning {
                // As often as the one of the two who was there less.
                both.append((place, min(own, place.visitCount)))
            }
        }
        bothGoBack = both.sorted { ($1.count, $1.place.lastVisitAt, $0.place.id.rawValue) < ($0.count, $0.place.lastVisitAt, $1.place.id.rawValue) }.map(\.place)
        newToMe = new.sorted { ($1.visitCount, $1.lastVisitAt, $0.id.rawValue) < ($0.visitCount, $0.lastVisitAt, $1.id.rawValue) }
    }
}
