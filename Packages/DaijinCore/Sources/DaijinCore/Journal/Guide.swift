import CoreGraphics
import Foundation

/// A few of the user's places, as one picture or as plain lines for a chat.
/// There is no field for what anything cost, for a day or for a spot on the
/// map, so none of them can be drawn or sent.
public struct Guide: Hashable, Codable, Sendable {
    /// With fewer it is a visit to share, and more don't fit on a picture.
    public static let least = 3
    public static let most = 6
    public static let longestTitle = 32

    public struct Stop: Identifiable, Hashable, Codable, Sendable {
        public var number: Int
        public var name: String
        /// The part of town.
        public var area: String?
        /// What the user has there most often, without anything that reads as a price.
        public var usual: String

        public var id: Int { number }

        /// - Parameter usual: As `PlacePage.usual` has it, most often first.
        public init(number: Int, name: String, area: String?, usual: [String]) {
            self.number = number
            self.name = Guide.oneLine(name)
            self.area = area.map(Guide.oneLine)
            let had = usual.lazy.map(VisitPicture.withoutPrices).first { !$0.isEmpty } ?? ""
            self.usual = Guide.oneLine(had.prefix(1).uppercased() + had.dropFirst())
        }

        /// "Mylapore · Filter coffee"
        public var facts: [String] { [area ?? "", usual].filter { !$0.isEmpty } }
    }

    public var title: String
    public var stops: [Stop]

    /// - Parameter title: As typed. Left empty, it is `fallback`.
    public init(title: String, fallback: String, stops: [Stop]) {
        let typed = Self.oneLine(title)
        self.title = typed.isEmpty ? fallback : String(typed.prefix(Self.longestTitle))
        self.stops = stops
    }

    /// "My Indiranagar" when all are there, else "My Bengaluru", else "My places".
    public static func title(areas: [String?], cities: [City?]) -> String {
        if let area = areas.first ?? nil, areas.allSatisfy({ $0 == area }) { return "My \(area)" }
        if let city = cities.first ?? nil, cities.allSatisfy({ $0 == city }) { return "My \(city.name)" }
        return "My places"
    }

    /// Every word on the picture, for VoiceOver.
    public var words: [String] { [title] + stops.map { (["\($0.number)", $0.name] + $0.facts).joined(separator: ", ") } }

    /// Lines anyone can read, whatever they read them in.
    public var text: String {
        ([title, ""] + stops.map { stop in
            "\(stop.number). " + [stop.name, stop.area ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") + (stop.usual.isEmpty ? "" : ": \(stop.usual)")
        }).joined(separator: "\n")
    }

    /// The "want to go" list as lines: each place and its part of town.
    public static func text(wanted: [Place]) -> String {
        (["Want to go", ""] + wanted.map { [oneLine($0.name), oneLine($0.neighbourhood ?? "")].filter { !$0.isEmpty }.joined(separator: ", ") })
            .joined(separator: "\n")
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Moves dots on a small map apart until each number can be read.
public enum DotSpread {
    /// - Parameters:
    ///   - gap: The least from one middle to the next.
    ///   - bounds: Where a middle may be.
    public static func apart(_ points: [CGPoint], by gap: CGFloat, in bounds: CGRect) -> [CGPoint] {
        var points = points
        for _ in 0..<60 {
            var hasMoved = false
            for one in points.indices {
                for other in points.indices where other > one {
                    let dx = points[other].x - points[one].x, dy = points[other].y - points[one].y
                    let distance = hypot(dx, dy)
                    guard distance < gap - 0.01 else { continue }
                    // At one address there is no direction, so each pair gets its own.
                    let turn = Double(one * 7 + other) * 2.4
                    let way = distance < 0.01 ? (x: cos(turn), y: sin(turn)) : (x: dx / distance, y: dy / distance)
                    let push = (gap - distance) / 2
                    points[one].x -= way.x * push
                    points[one].y -= way.y * push
                    points[other].x += way.x * push
                    points[other].y += way.y * push
                    hasMoved = true
                }
            }
            for index in points.indices {
                points[index].x = min(bounds.maxX, max(bounds.minX, points[index].x))
                points[index].y = min(bounds.maxY, max(bounds.minY, points[index].y))
            }
            if !hasMoved { break }
        }
        return points
    }
}
