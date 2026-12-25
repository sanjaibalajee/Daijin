import DaijinCore
import MapKit
import SwiftUI

/// Search over the map: the user's own places first, then starter places by
/// name, then what Apple suggests in this city among places to eat and drink.
struct PlaceSearchSheet: View {
    var map: MapModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSearching = true
    @State private var apple = AppleSearch()
    @State private var resolving: AppleSearch.Suggestion.ID?

    var body: some View {
        NavigationStack {
            Page {
                if query.isEmpty {
                    group("Want to go", saved)
                    group("Visited", visited)
                } else {
                    group("Your places", own)
                    group("Places", starters)
                    appleGroup
                }
            }
            .overlay {
                if isEmpty {
                    Text(query.isEmpty ? "No places yet" : "No places found")
                        .foregroundStyle(Color.secondaryInk)
                        .accessibilityIdentifier("search-empty")
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("search-close")
                }
            }
            .searchable(text: $text, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cafés, restaurants, bars")
            .autocorrectionDisabled()
        }
        .presentationDetents([.large])
        .onChange(of: query) { apple.suggest(query, in: map.city) }
        .onAppear {
            #if DEBUG
            if text.isEmpty { text = MapDebug.query }
            #endif
        }
    }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    // MARK: - What is listed

    private var saved: [Pin] { map.ownPins.filter { $0.kind == .saved } }
    private var visited: [Pin] { map.ownPins.filter { $0.kind == .visited } }

    private var own: [Pin] {
        map.ownPins.filter { $0.place.name.localizedStandardContains(query) || ($0.place.neighbourhood ?? "").localizedStandardContains(query) }
    }

    private var starters: [Pin] { query.count < 2 ? [] : map.starters(matching: query) }

    /// Apple's suggestions, without the places already listed above them.
    private var suggestions: [AppleSearch.Suggestion] {
        let listed = Set((own + starters).map { $0.place.name.lowercased() })
        return apple.suggestions.filter { !listed.contains($0.title.lowercased()) }
    }

    private var isEmpty: Bool {
        query.isEmpty ? map.ownPins.isEmpty : own.isEmpty && starters.isEmpty && suggestions.isEmpty && !apple.isAsking
    }

    @ViewBuilder
    private func group(_ title: String, _ pins: [Pin]) -> some View {
        if !pins.isEmpty {
            heading(title)
            ForEach(pins) { pin in
                Button { pick(pin.place) } label: {
                    SearchRow(symbol: pin.kind == .saved ? "bookmark" : pin.place.category.symbol, name: pin.place.name, detail: pin.place.neighbourhood)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("search-result")
            }
        }
    }

    @ViewBuilder
    private var appleGroup: some View {
        if !suggestions.isEmpty {
            heading("Apple Maps")
            ForEach(suggestions) { suggestion in
                Button { Task { await pick(suggestion) } } label: {
                    SearchRow(symbol: "mappin", name: suggestion.title, detail: suggestion.subtitle, isBusy: resolving == suggestion.id)
                }
                .buttonStyle(PressableStyle())
                .disabled(resolving != nil)
                .accessibilityIdentifier("search-suggestion")
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            // A heading brings its own room above: nothing else parts two groups.
            .padding(.bottom, Space.half)
            .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Picking

    private func pick(_ place: Place) {
        dismiss()
        map.show(place)
    }

    /// Asks Apple where the suggestion is. Only its identifier, the name as
    /// shown here and the coordinate go on from here.
    private func pick(_ suggestion: AppleSearch.Suggestion) async {
        resolving = suggestion.id
        defer { resolving = nil }
        guard let found = await apple.place(for: suggestion, in: map.city) else { return }
        pick(found)
    }
}

/// One line: what kind of place, its name, and where.
private struct SearchRow: View {
    var symbol: String
    var name: String
    var detail: String?
    var isBusy = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.medium) {
            IconSlot(symbol)
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
            line {
                Text(name).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if isBusy {
                    ProgressView()
                } else if let detail, !detail.isEmpty {
                    Text(detail).type(.sub).lineLimit(1)
                }
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Apple's suggestions while typing, limited to one city and to places that
/// serve food or drink. Nothing it returns is stored.
@Observable
final class AppleSearch: NSObject, MKLocalSearchCompleterDelegate {
    struct Suggestion: Identifiable, Hashable {
        var title: String
        var subtitle: String
        var id: String { "\(title)\n\(subtitle)" }
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var isAsking = false

    @ObservationIgnored private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = .pointOfInterest
        completer.pointOfInterestFilter = Self.food
        completer.delegate = self
        return completer
    }()
    @ObservationIgnored private var completions: [Suggestion.ID: MKLocalSearchCompletion] = [:]

    private static let food = MKPointOfInterestFilter(including: [.cafe, .restaurant, .bakery, .brewery, .winery, .nightlife, .foodMarket])

    func suggest(_ text: String, in city: City) {
        guard text.count >= 2 else {
            completer.cancel()
            suggestions = []
            isAsking = false
            return
        }
        completer.region = city.searchRegion
        if #available(iOS 18, *) { completer.regionPriority = .required }
        isAsking = true
        completer.queryFragment = text
    }

    /// Where a suggestion is. From Apple's answer only the place's identifier
    /// and its coordinate are taken; the name is the one the user picked.
    func place(for suggestion: Suggestion, in city: City) async -> Place? {
        guard let completion = completions[suggestion.id] else { return nil }
        let request = MKLocalSearch.Request(completion: completion)
        request.region = city.searchRegion
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = Self.food
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        let coordinate: CLLocationCoordinate2D
        if #available(iOS 26, *) {
            coordinate = item.location.coordinate
        } else {
            coordinate = item.placemark.coordinate
        }
        let appleID = item.identifier?.rawValue
        return Place(
            // The same place found twice is one place.
            id: appleID.map { Place.ID("apple.\($0)") } ?? .make(),
            name: suggestion.title, coordinate: Coordinate(coordinate), category: .other, origin: .apple, appleID: appleID, createdAt: .now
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
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        // No network, or nothing found: the user's own places are still listed.
        suggestions = []
        isAsking = false
    }
}
