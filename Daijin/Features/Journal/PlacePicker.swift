import DaijinCore
import SwiftUI

/// Picks a place: for a visit that has the wrong one, or for a payment that
/// has none. The same search as on the map: the user's own places first, then
/// starter places by name, then what Apple suggests in this city.
struct PlacePicker: View {
    var title: String
    /// What the search starts with: the shop's name, for a payment.
    var query = ""
    /// Where Apple is asked. Left out, the city of the last visit.
    var city: City?
    var onPick: (Place) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var own: [DaijinCore.MapPin]?
    @State private var searchCity = City.chennai
    @State private var apple = AppleSearch()
    @State private var resolving: AppleSearch.Suggestion.ID?

    var body: some View {
        NavigationStack {
            Page {
                if typed.isEmpty {
                    group("Your places", own ?? [])
                } else {
                    group("Your places", matching)
                    starterGroup
                    appleGroup
                }
            }
            .overlay {
                if isEmpty {
                    Text(typed.isEmpty ? "No places yet" : "No places found")
                        .foregroundStyle(Color.secondaryInk)
                        .accessibilityIdentifier("picker-empty")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("picker-close")
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cafés, restaurants, bars")
            .autocorrectionDisabled()
            .task { await load() }
        }
        .presentationDetents([.large])
        .onChange(of: typed) { apple.suggest(typed, in: searchCity) }
    }

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }

    // MARK: - What is listed

    /// The user's places that go by this name. A bank writes more than the sign
    /// over the door says, so the name may also be inside what was typed.
    private var matching: [DaijinCore.MapPin] {
        (own ?? []).filter {
            $0.place.name.localizedStandardContains(typed) || typed.localizedStandardContains($0.place.name)
                || ($0.place.neighbourhood ?? "").localizedStandardContains(typed)
        }
    }

    private var starters: [SeedPlace] {
        guard typed.count >= 2 else { return [] }
        let known = Set((own ?? []).map(\.place.id))
        return app.catalogue.places.lazy
            .filter { !known.contains($0.placeID) && ($0.name.localizedStandardContains(typed) || typed.localizedStandardContains($0.name)) }
            .sorted { ($0.city == searchCity ? 0 : 1, $0.name) < ($1.city == searchCity ? 0 : 1, $1.name) }
            .prefix(30).map { $0 }
    }

    /// Apple's suggestions, without the places already listed above them.
    private var suggestions: [AppleSearch.Suggestion] {
        let listed = Set(matching.map { $0.place.name.lowercased() } + starters.map { $0.name.lowercased() })
        return apple.suggestions.filter { !listed.contains($0.title.lowercased()) }
    }

    private var isEmpty: Bool {
        guard let own else { return false }
        return typed.isEmpty ? own.isEmpty : matching.isEmpty && starters.isEmpty && suggestions.isEmpty && !apple.isAsking
    }

    @ViewBuilder
    private func group(_ title: String, _ pins: [DaijinCore.MapPin]) -> some View {
        if !pins.isEmpty {
            heading(title)
            ForEach(pins) { pin in
                Button { pick(pin.place) } label: {
                    PlaceLine(symbol: pin.visitCount == 0 ? "bookmark" : pin.place.category.symbol, name: pin.place.name, detail: pin.place.neighbourhood)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("picker-result")
            }
        }
    }

    @ViewBuilder
    private var starterGroup: some View {
        let found = starters
        if !found.isEmpty {
            heading("Places")
            // With a city to name, every area goes under its name, not only the long ones.
            let isStacked = found.contains { $0.city != searchCity }
            ForEach(found) { seed in
                Button { pick(seed.place(now: .now)) } label: {
                    PlaceLine(symbol: seed.category.symbol, name: seed.name, detail: area(of: seed), isStacked: isStacked)
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("picker-result")
            }
        }
    }

    @ViewBuilder
    private var appleGroup: some View {
        if !suggestions.isEmpty {
            heading("Apple Maps")
            ForEach(suggestions) { suggestion in
                Button { Task { await pick(suggestion) } } label: {
                    PlaceLine(symbol: "mappin", name: suggestion.title, detail: suggestion.subtitle, isBusy: resolving == suggestion.id)
                }
                .buttonStyle(PressableStyle())
                .disabled(resolving != nil)
                .accessibilityIdentifier("picker-suggestion")
            }
        }
    }

    /// "Mylapore", and "Jayanagar, Bengaluru" for a starter place in the other city.
    private func area(of seed: SeedPlace) -> String? {
        let words = [seed.neighbourhood, seed.city == searchCity ? nil : seed.city.name].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            // A heading brings its own room above: nothing else parts two groups.
            .padding(.bottom, Space.half)
            .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Doing

    private func load() async {
        text = query
        guard let journal = app.journal else { return }
        let last = try? await journal.lastVisit(asOf: app.now)
        searchCity = city ?? last?.place.city ?? app.chosenCity ?? .chennai
        own = (try? await journal.mapPins()) ?? []
        if !typed.isEmpty { apple.suggest(typed, in: searchCity) }
    }

    private func pick(_ place: Place) {
        dismiss()
        onPick(place)
    }

    /// Asks Apple where the suggestion is. Only its identifier, the name as
    /// shown here and the coordinate go on from here.
    private func pick(_ suggestion: AppleSearch.Suggestion) async {
        resolving = suggestion.id
        defer { resolving = nil }
        guard let found = await apple.place(for: suggestion, in: searchCity) else { return }
        pick(found)
    }
}

/// One line: what kind of place, its name, and where.
struct PlaceLine: View {
    var symbol: String
    var name: String
    var detail: String?
    var isBusy = false
    /// The area under the name even where both would fit on one line.
    var isStacked = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Beside many lines of large text the icon stays with the first.
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.medium) {
            IconSlot(symbol)
            if typeSize.isAccessibilitySize {
                stacked(lines: nil)
            } else if isStacked {
                stacked(lines: 1)
            } else {
                // One line when the name and the area both fit; the area drops under the name when
                // they don't, so two outlets of the same chain can still be told apart.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
                        Text(name).lineLimit(1)
                        Spacer(minLength: 0)
                        trailing.fixedSize()
                    }
                    stacked(lines: 1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, Space.small)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func stacked(lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).lineLimit(lines)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var trailing: some View {
        if isBusy {
            ProgressView()
        } else if let detail, !detail.isEmpty {
            Text(detail).type(.sub).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        }
    }
}
