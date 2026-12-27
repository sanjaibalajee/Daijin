import DaijinCore
import SwiftUI

/// A visited place that can be in a guide, and what its line on it needs.
struct GuideChoice: Identifiable, Hashable {
    var place: Place
    var area: String?
    var visitCount: Int

    var id: Place.ID { place.id }
}

/// The places a guide is of, in the order they were ticked.
struct GuideDraft: Identifiable {
    let id = UUID()
    var choices: [GuideChoice]
}

/// Which of the user's places go into a guide: three to six they have been to,
/// of a city or of one part of it. The order they are ticked in is the order
/// they are numbered in.
struct GuidePicker: View {
    @State var city: City
    @Environment(AppModel.self) private var app
    /// Every city's, most visited first.
    @State private var all: [GuideChoice]?
    @State private var area: String?
    @State private var ticked: [Place.ID] = []
    /// The user changed the ticks, so another read leaves them.
    @State private var isTouched = false
    @State private var draft: GuideDraft?

    private var local: [GuideChoice] { (all ?? []).filter { $0.place.city == city } }
    private var shown: [GuideChoice] { area.map { area in local.filter { $0.area == area } } ?? local }
    private var isFull: Bool { ticked.count >= Guide.most }

    var body: some View {
        Page {
            if let all, !all.isEmpty { scope(all) }
            ForEach(shown) { row($0) }
        }
        .overlay {
            if all != nil, shown.count < Guide.least {
                CatNote("A guide needs three places you have been to", .pickPlaces, width: 220).accessibilityIdentifier("guide-empty")
            }
        }
        .bottomAction {
            if shown.count >= Guide.least {
                WideButton("Next") {
                    let choices = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    draft = GuideDraft(choices: ticked.compactMap { choices[$0] })
                }
                .disabled(ticked.count < Guide.least)
                .accessibilityIdentifier("guide-next")
            }
        }
        // Says why the button waits, and why a seventh can't be ticked.
        .navigationTitle("Pick 3 to 6 places")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(Haptic.selection, trigger: ticked) { _, _ in isTouched }
        .task(id: app.journalRevision) { await load() }
        .sheet(item: $draft) { GuideView(choices: $0.choices) }
    }

    /// "Chennai", or a part of it with enough places for a guide of its own.
    private func scope(_ all: [GuideChoice]) -> some View {
        let cities = City.allCases.filter { city in city == self.city || all.contains { $0.place.city == city } }
        return Menu {
            ForEach(cities) { city in
                Section {
                    Button(city.name) { look(at: city, area: nil) }
                    ForEach(areas(of: city, in: all), id: \.self) { area in Button(area) { look(at: city, area: area) } }
                }
            }
        } label: {
            HStack(spacing: Space.small) {
                Text(area ?? city.name).fontWeight(.semibold)
                Image(systemName: "chevron.down").type(.stamp).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
            }
            .frame(minHeight: Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Where, \(area ?? city.name)")
        .accessibilityIdentifier("guide-where")
    }

    private func areas(of city: City, in all: [GuideChoice]) -> [String] {
        let counts = Dictionary(grouping: all.filter { $0.place.city == city }.compactMap(\.area)) { $0 }.mapValues(\.count)
        return counts.filter { $0.value >= Guide.least }.keys.sorted()
    }

    private func row(_ choice: GuideChoice) -> some View {
        let number = ticked.firstIndex(of: choice.id).map { $0 + 1 }
        return Button { tick(choice.id) } label: {
            HStack(spacing: Space.small) {
                PlaceLine(symbol: choice.place.category.symbol, name: choice.place.name, detail: area == nil ? choice.area : nil)
                Image(systemName: number.map { "\($0).circle.fill" } ?? "circle")
                    .imageScale(.large)
                    .foregroundStyle(number == nil ? Color.secondaryInk : .primary)
                    .accessibilityHidden(true)
            }
            .opacity(number == nil && isFull ? 0.4 : 1)
        }
        .buttonStyle(PressableStyle())
        .disabled(number == nil && isFull)
        .accessibilityElement(children: .combine)
        .accessibilityValue(number.map { "Number \($0)" } ?? "Not picked")
        .accessibilityAddTraits(number == nil ? [] : .isSelected)
        .accessibilityIdentifier("guide-place")
    }

    private func tick(_ id: Place.ID) {
        isTouched = true
        if let index = ticked.firstIndex(of: id) { ticked.remove(at: index) } else if !isFull { ticked.append(id) }
    }

    private func look(at city: City, area: String?) {
        self.city = city
        self.area = area
        isTouched = false
        tickMostVisited()
    }

    /// The most visited to begin with, a full picture without being a crowded one.
    private func tickMostVisited() { ticked = shown.prefix(4).map(\.id) }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            let finder = AreaFinder(catalogue: app.catalogue, places: try await journal.places())
            // A guide is for going there, so none that shut.
            let next = try await journal.mapPins()
                .filter { $0.standing == .visited }
                .map { GuideChoice(place: $0.place, area: finder.area(of: $0.place), visitCount: $0.visitCount) }
                .sorted { ($1.visitCount, $0.place.name) < ($0.visitCount, $1.place.name) }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            all = next
            let known = Set(next.map(\.id))
            if isTouched { ticked.removeAll { !known.contains($0) } } else { tickMostVisited() }
            #if DEBUG
            // `-profilePage guide-picture` goes on to the picture.
            if JournalDebug.profilePage == "guide-picture", draft == nil, ticked.count >= Guide.least {
                draft = GuideDraft(choices: next.filter { ticked.contains($0.id) })
            }
            #endif
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your places couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}
