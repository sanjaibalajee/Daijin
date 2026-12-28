import Foundation

/// Which paws on the user's own visits were looked at, so that a new one walks
/// in once and never again. Kept on this iPhone and told to nobody.
public struct PawLog: Codable, Hashable, Sendable {
    private struct Entry: Codable, Hashable, Sendable {
        var visit: Visit.ID
        var people: [SocialProfile.ID]
    }

    /// The visit looked at last is last.
    private var entries: [Entry] = []
    /// More than anyone goes back to. The oldest are forgotten.
    static let most = 300

    public init() {}

    /// Those whose paw wasn't there the last time, in the order given. From now
    /// on they were. One taken back and given again is not new.
    public mutating func look(at paws: [SocialProfile.ID], on visit: Visit.ID) -> [SocialProfile.ID] {
        guard !paws.isEmpty else { return [] }
        let index = entries.firstIndex { $0.visit == visit }
        var entry = index.map { entries.remove(at: $0) } ?? Entry(visit: visit, people: [])
        let new = paws.filter { !entry.people.contains($0) }
        entry.people += new
        entries.append(entry)
        entries = entries.suffix(Self.most)
        return new
    }
}
