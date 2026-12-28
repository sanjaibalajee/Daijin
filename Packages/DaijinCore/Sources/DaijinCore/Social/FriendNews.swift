import Foundation

/// What the lock screen says about friends, put into one line however much
/// there was. It names people and never a place.
public struct FriendNews: Hashable, Sendable {
    public struct Item: Identifiable, Hashable, Sendable {
        /// What a tap on the notice opens.
        public var id: String
        public var words: String
        /// The first name of a friend with "Notify me" on, for a visit of theirs.
        public var bell: String?

        public init(id: String, words: String, bell: String? = nil) {
            self.id = id
            self.words = words
            self.bell = bell
        }
    }

    /// What is to be said now.
    public var items: [Item]

    /// - Parameters:
    ///   - news: Everything that counts as new.
    ///   - told: What was said or seen before.
    ///   - all: Whether the user wants to hear of everything. Otherwise only of
    ///     the friends whose bell is on.
    public init(_ news: [Item], told: Set<String>, all: Bool) {
        items = news.filter { !told.contains($0.id) && (all || $0.bell != nil) }
    }

    /// `nil` when there is nothing to say. Friends with a bell are named, also
    /// among many other things.
    public var line: String? {
        guard items.count > 1 else { return items.first?.words }
        let names = items.compactMap(\.bell).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let rest = items.count { $0.bell == nil }
        guard !names.isEmpty else { return "\(items.count) new things from friends" }
        let who = names.count > 2 ? "\(names[0]) and \(names.count - 1) others were" : names.count == 2 ? "\(names[0]) and \(names[1]) were" : "\(names[0]) was"
        let line = "\(who) somewhere to eat"
        return rest == 0 ? line : "\(line), and \(rest) more new \(rest == 1 ? "thing" : "things")"
    }
}
