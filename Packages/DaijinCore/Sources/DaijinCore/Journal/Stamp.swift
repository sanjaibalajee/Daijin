import Foundation

/// A small reward: one for the first visit to a place and one for the fifth
/// day there. Two visits on one day are one dinner, so days are counted.
/// Worked out from the visits every time and never stored, so deleting a visit
/// takes its stamp along. No streaks, and nothing is ever lost by staying home.
public struct Stamp: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case firstVisit
        case regular
    }

    /// Days at one place that make the user a regular there.
    public static let visitsToBeRegular = 5

    public var kind: Kind
    public var placeID: Place.ID
    /// The visit that earned it.
    public var visitID: Visit.ID
    public var earnedAt: Date

    public var id: String { "\(kind.rawValue).\(placeID.rawValue)" }

    /// Every stamp these visits hold, oldest first. Deleted visits and visits
    /// without a place earn nothing.
    public static func stamps(from visits: [Visit], calendar: Calendar = .current) -> [Stamp] {
        byPlace(visits).flatMap { placeID, visits -> [Stamp] in
            var stamps = [Stamp(kind: .firstVisit, placeID: placeID, visitID: visits[0].id, earnedAt: visits[0].startedAt)]
            var days: Set<DateComponents> = []
            let opening = visits.filter { days.insert($0.localDay(in: calendar)).inserted }
            if opening.count >= visitsToBeRegular {
                let fifth = opening[visitsToBeRegular - 1]
                stamps.append(Stamp(kind: .regular, placeID: placeID, visitID: fifth.id, earnedAt: fifth.startedAt))
            }
            return stamps
        }
        .sorted { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) }
    }

    /// What adding this visit brought: the place's first visit, or its fifth
    /// day. Counted, not dated, so a payment from last month that turns up today
    /// doesn't hand out a stamp the place already has.
    public static func earned(by visitID: Visit.ID, among visits: [Visit], calendar: Calendar = .current) -> [Stamp] {
        guard let visit = visits.first(where: { $0.id == visitID }), !visit.isDeleted, let placeID = visit.placeID else { return [] }
        let others = Set(visits.filter { $0.id != visitID && !$0.isDeleted && $0.placeID == placeID }.map { $0.localDay(in: calendar) })
        let isNewDay = !others.contains(visit.localDay(in: calendar))
        let kind: Kind? = others.isEmpty ? .firstVisit : isNewDay && others.count == visitsToBeRegular - 1 ? .regular : nil
        return kind.map { [Stamp(kind: $0, placeID: placeID, visitID: visitID, earnedAt: visit.startedAt)] } ?? []
    }

    /// Live visits of each place, oldest first.
    private static func byPlace(_ visits: [Visit]) -> [Place.ID: [Visit]] {
        Dictionary(grouping: visits.filter { !$0.isDeleted && $0.placeID != nil }) { $0.placeID! }
            .mapValues { $0.sorted { ($0.startedAt, $0.createdAt, $0.id.rawValue) < ($1.startedAt, $1.createdAt, $1.id.rawValue) } }
    }
}
