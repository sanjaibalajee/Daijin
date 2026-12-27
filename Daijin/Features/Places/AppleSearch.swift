import DaijinCore
import MapKit
import Observation

/// Apple's suggestions while typing, limited to one city or town and to places that
/// serve food or drink. Nothing it returns is stored.
///
/// It is handed what the user types and nothing else. A shop's name as a bank
/// wrote it never goes here: that text stays on this iPhone.
@Observable
final class AppleSearch: NSObject, MKLocalSearchCompleterDelegate {
    struct Suggestion: Identifiable, Hashable {
        var title: String
        var subtitle: String
        var id: String { "\(title)\n\(subtitle)" }
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var isAsking = false
    /// Apple couldn't be reached, which is not the same as nothing found.
    private(set) var didFail = false

    @ObservationIgnored private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = .pointOfInterest
        completer.pointOfInterestFilter = Self.food
        completer.delegate = self
        return completer
    }()
    @ObservationIgnored private var completions: [Suggestion.ID: MKLocalSearchCompletion] = [:]

    private static let food = MKPointOfInterestFilter(including: [.cafe, .restaurant, .bakery, .brewery, .winery, .nightlife, .foodMarket])

    func suggest(_ text: String, in region: MKCoordinateRegion) {
        guard text.count >= 2 else {
            completer.cancel()
            suggestions = []
            isAsking = false
            didFail = false
            return
        }
        completer.region = region
        if #available(iOS 18, *) { completer.regionPriority = .required }
        isAsking = true
        completer.queryFragment = text
    }

    /// What a suggestion is and where. The name is the one the user picked.
    func place(for suggestion: Suggestion, in region: MKCoordinateRegion) async -> PlaceDraft? {
        guard let completion = completions[suggestion.id] else { return nil }
        let request = MKLocalSearch.Request(completion: completion)
        request.region = region
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = Self.food
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        let coordinate = if #available(iOS 26, *) { item.location.coordinate } else { item.placemark.coordinate }
        return PlaceDraft(
            name: suggestion.title, coordinate: Coordinate(coordinate), category: AppleDetails(item).category ?? .other,
            isApple: true, appleID: item.identifier?.rawValue
        )
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        var found: [Suggestion] = []
        completions = [:]
        for completion in completer.results {
            let suggestion = Suggestion(title: completion.title, subtitle: completion.subtitle)
            guard completions[suggestion.id] == nil else { continue }
            completions[suggestion.id] = completion
            found.append(suggestion)
        }
        suggestions = Array(found.prefix(12))
        isAsking = false
        didFail = false
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        // No network, or nothing found: the user's own places are still listed.
        suggestions = []
        isAsking = false
        didFail = (error as? MKError)?.code != .placemarkNotFound
    }
}
