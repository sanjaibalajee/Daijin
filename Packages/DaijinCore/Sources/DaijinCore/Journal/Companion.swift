import Foundation
import GRDB

/// Someone who was there, as the user calls them: "Amma", "Karthik". A note of
/// the user's own, about people who may never have Daijin.
///
/// It stays in this file. `Visit` has no field for it, and everything that is
/// uploaded, shared as a picture, shown in the widget or found in Spotlight is
/// made from a `Visit` and a `Place`, so it can't get there.
public struct Companion: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<Companion>

    public static let longestName = 40

    public let id: ID
    public internal(set) var name: String
    /// What tells two names apart, so "amma" and "Amma " are one person.
    var key: String
    public var createdAt: Date

    init(id: ID = .make(), name: String, createdAt: Date) {
        self.id = id
        self.name = name
        self.key = Self.key(of: name)
        self.createdAt = createdAt
    }

    /// Whether two names, as typed, mean one person.
    public static func isSame(_ one: String, _ other: String) -> Bool { key(of: one) == key(of: other) }

    static func key(of name: String) -> String {
        let words = PlainText.words(name)
        return words.isEmpty ? PlainText.folded(PlainText.line(name)) : words.joined(separator: " ")
    }

    /// A name as it is kept: one line, no stray marks at its ends, and a
    /// capital where it was typed all small. `nil` for nothing.
    public static func tidy(_ typed: String) -> String? {
        let ends = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:@&+/."))
        let line = PlainText.line(typed).trimmingCharacters(in: ends)
        let name = String(line.prefix(longestName)).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard name == name.lowercased() else { return name }
        return name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Everyone in one typed line, each once: "amma, Karthik and appa".
    public static func names(in typed: String) -> [String] {
        let parts = typed.replacing(#/\s(?i:and)\s/#, with: ",").split { ",;&+\n".contains($0) }
        return unique(parts.compactMap { tidy(String($0)) })
    }

    static func unique(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        return names.filter { seen.insert(key(of: $0)).inserted }
    }
}

extension Companion: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "companion"
}

/// Who was at which visit.
struct VisitCompanion: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "visitCompanion"

    var visitID: Visit.ID
    var companionID: Companion.ID
    /// In the order the user named them.
    var position: Int
}

/// Someone and how often they were there.
public struct CompanionSummary: Identifiable, Hashable, Sendable {
    public var companion: Companion
    public var visitCount: Int
    public var firstVisitAt: Date
    public var lastVisitAt: Date

    public var id: Companion.ID { companion.id }
    public var name: String { companion.name }
}

/// Everything someone's page shows.
public struct CompanionPage: Hashable, Sendable {
    public var companion: Companion
    /// Newest first.
    public var rows: [JournalRow]
    /// Most often first.
    public var places: [Recap.TopPlace]

    public var firstVisitAt: Date? { rows.last?.visit.startedAt }
}
