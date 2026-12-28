import Foundation

/// A point on the map as two plain numbers, so the core needs no CoreLocation.
public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Metres over the ground. Exact to well under a metre across a city.
    public func distance(to other: Coordinate) -> Double {
        let earthRadius = 6_371_008.8
        let radians = Double.pi / 180
        let latitudeSpan = (other.latitude - latitude) * radians
        let longitudeSpan = (other.longitude - longitude) * radians
        let half = sin(latitudeSpan / 2) * sin(latitudeSpan / 2)
            + cos(latitude * radians) * cos(other.latitude * radians) * sin(longitudeSpan / 2) * sin(longitudeSpan / 2)
        return 2 * earthRadius * asin(min(1, half.squareRoot()))
    }
}

/// A city Daijin has starter places for.
public enum City: String, Codable, Sendable, CaseIterable, Identifiable {
    case chennai
    case bengaluru

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .chennai: "Chennai"
        case .bengaluru: "Bengaluru"
        }
    }

    /// Where the map opens.
    public var centre: Coordinate {
        switch self {
        case .chennai: Coordinate(latitude: 13.0827, longitude: 80.2707)
        case .bengaluru: Coordinate(latitude: 12.9716, longitude: 77.5946)
        }
    }

    /// Metres from the centre that still count as the city, suburbs and airport
    /// included.
    public var radius: Double { 35_000 }

    /// The city a point lies in, or the nearer one if it ever lies in two.
    public static func containing(_ coordinate: Coordinate) -> City? {
        allCases
            .map { (city: $0, distance: $0.centre.distance(to: coordinate)) }
            .filter { $0.distance <= $0.city.radius }
            .min { $0.distance < $1.distance }?.city
    }
}
