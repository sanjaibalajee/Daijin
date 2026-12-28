import Foundation

/// Who sees a new photo from each kind of place, where the user wants it other
/// than Daijin does by itself.
///
/// Only for photos still to come: a change here never shows friends an earlier
/// one, and never takes one back.
public struct AudienceDefaults: Codable, Hashable, Sendable {
    /// By the kind's stored name. One this Daijin doesn't know, from a newer
    /// one's backup, is kept and does nothing.
    private var chosen: [String: String] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        chosen = try decoder.singleValueContainer().decode([String: String].self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(chosen)
    }

    public var isEmpty: Bool { chosen.isEmpty }

    /// A photo whose place isn't known stays with the user, whatever is chosen.
    public func audience(at category: PlaceCategory?) -> Visit.Audience {
        guard let category else { return Visit.defaultAudience(at: nil) }
        return chosen[category.rawValue].flatMap(Visit.Audience.init(rawValue:)) ?? Visit.defaultAudience(at: category)
    }

    public mutating func set(_ audience: Visit.Audience, at category: PlaceCategory) {
        chosen[category.rawValue] = audience == Visit.defaultAudience(at: category) ? nil : audience.rawValue
    }

    /// Gives a visit its audience, or a new one after its place changed.
    ///
    /// Where the user's default isn't Daijin's own, the visit is stored as one
    /// they chose, because that is what `SharePolicy` goes by. A visit without a
    /// photo never reaches friends, and stays free of any choice: that is how
    /// `JournalKeeper` tells the ones it may take away again.
    ///
    /// - Parameters:
    ///   - old: The kind of place it was at before. Left out for a photo just
    ///     taken. Correcting the place of an earlier one never shows it to more
    ///     people than Daijin itself would, since it may be from before the
    ///     user had friends here.
    func settle(_ visit: inout Visit, at category: PlaceCategory?, before old: PlaceCategory?? = .none) {
        guard !visit.isAudienceChosen else {
            // Possibly the user's own word, so it can only become more private.
            guard let old else { return }
            let followed = visit.audience == audience(at: old) && visit.audience != Visit.defaultAudience(at: old)
            let next = audience(at: category)
            if followed, next.reach < visit.audience.reach { visit.audience = next }
            return
        }
        let usual = Visit.defaultAudience(at: category)
        guard visit.moment != nil, old == nil || usual == .friends else {
            visit.audience = usual
            return
        }
        visit.audience = audience(at: category)
        visit.isAudienceChosen = visit.audience != usual
    }

    // MARK: - On this iPhone

    private static let key = "audienceDefaults"

    public static func load(from defaults: UserDefaults) -> AudienceDefaults {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AudienceDefaults.self, from: $0) } ?? AudienceDefaults()
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(isEmpty ? nil : try? JSONEncoder().encode(self), forKey: Self.key)
    }

    public static func forget(in defaults: UserDefaults) { defaults.removeObject(forKey: key) }
}
