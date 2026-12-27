import Foundation

/// What the user can send when something is wrong: the exact text, which they
/// read before it goes anywhere.
///
/// There is a field for a version and for how many visits there are, and none
/// for an amount, a place, a name or anything a bank wrote. What isn't here
/// can't be sent by mistake.
public struct ProblemReport: Codable, Hashable, Sendable {
    /// How much there is of something, never what.
    public struct Counts: Codable, Hashable, Sendable {
        public var visits = 0
        public var photos = 0
        public var places = 0
        public var entries = 0
        public var waitingInReview = 0
        public var friends = 0

        public init() {}
    }

    /// Something that went wrong while Daijin ran, as iOS reported it. Numbers
    /// only: iOS also hands over sentences, and one can quote what was on screen.
    public struct Trouble: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case crash
            case hang
        }

        public var kind: Kind
        public var day: Date
        public var version: String
        /// How the system ended it, as its number.
        public var signal: Int?
        public var exception: Int?
        /// How long the app didn't answer.
        public var seconds: Double?

        public init(kind: Kind, day: Date, version: String, signal: Int? = nil, exception: Int? = nil, seconds: Double? = nil) {
            self.kind = kind
            self.day = day
            self.version = ProblemReport.plain(version)
            self.signal = signal
            self.exception = exception
            self.seconds = seconds
        }
    }

    public var version: String
    /// "iPhone17,1".
    public var model: String
    public var system: String
    public var isSample: Bool
    /// Which ways in are switched on, by the app's own names for them.
    public var sources: [SourceChannel]
    public var isSignedIn: Bool
    public var counts: Counts
    public var troubles: [Trouble]

    public init(
        version: String, model: String, system: String, isSample: Bool, sources: [SourceChannel], isSignedIn: Bool, counts: Counts, troubles: [Trouble]
    ) {
        self.version = Self.plain(version)
        self.model = Self.plain(model)
        self.system = Self.plain(system)
        self.isSample = isSample
        self.sources = sources
        self.isSignedIn = isSignedIn
        self.counts = counts
        self.troubles = troubles
    }

    public var text: String {
        var lines = [
            "Daijin \(version)", "\(model), iOS \(system)",
            isSample ? "Sample data" : "Own journal",
            "Visits \(counts.visits), photos \(counts.photos), places \(counts.places)",
            "Payments \(counts.entries), to review \(counts.waitingInReview)",
            isSignedIn ? "Signed in, friends \(counts.friends)" : "Not signed in",
            "Sources: " + (sources.isEmpty ? "none" : sources.map(\.name).joined(separator: ", ")),
        ]
        lines.append(troubles.isEmpty ? "No crashes or hangs noted" : "Lately:")
        return (lines + troubles.map(\.line)).joined(separator: "\n")
    }

    /// Short, and only what a version or a model is written with. These three
    /// come from outside this file, and nothing else is let through in them.
    fileprivate static func plain(_ text: String) -> String {
        String(text.filter { $0.isASCII && ($0.isLetter || $0.isNumber || " .,()-".contains($0)) }.prefix(40))
    }
}

extension ProblemReport.Trouble {
    fileprivate var line: String {
        let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        var parts = ["\(kind == .crash ? "Crash" : "Hang") on \(day.formatted(style)), \(version)"]
        if let exception { parts.append("exception \(exception)") }
        if let signal { parts.append("signal \(signal)") }
        if let seconds { parts.append("\(Int(seconds.rounded(.up))) s") }
        return parts.joined(separator: ", ")
    }

    /// The latest first, and only so many: older ones say little about today's Daijin.
    public static func kept(_ troubles: [Self], now: Date) -> [Self] {
        Array(Set(troubles).filter { $0.day > now - 60 * 86_400 }.sorted { ($1.day, $1.version) < ($0.day, $0.version) }.prefix(10))
    }
}
