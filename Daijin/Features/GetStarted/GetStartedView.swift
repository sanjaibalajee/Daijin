import DaijinCore
import SwiftUI

/// The first launch: what this is, then a city and a few places to put on the
/// map, so that it opens on something of the user's own.
struct GetStartedView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Step] = []
    @State private var isWorking = false
    @State private var isPickingBackup = false

    private enum Step: Hashable { case places }

    var body: some View {
        NavigationStack(path: $path) {
            welcome
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: Step.self) { _ in FirstPlaces() }
        }
        #if DEBUG
        .onAppear { if StartDebug.screen != nil, path.isEmpty { path = [.places] } }
        #endif
    }

    private var welcome: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                CatView(pose: .welcome).frame(maxWidth: 320)
                Text("A map of where you eat")
                    .type(.display)
                    .multilineTextAlignment(.center)
            }
            .padding(Space.page)
        }
        .background(Color.ground)
        .bottomAction {
            VStack(spacing: Space.small) {
                WideButton("Start") { path = [.places] }
                    .accessibilityIdentifier("start-personal")
                QuietButton("Try with sample data") {
                    isWorking = true
                    Task {
                        await model.startWithDemo()
                        isWorking = false
                    }
                }
                .accessibilityIdentifier("start-demo")
                QuietButton("Bring back a backup") { isPickingBackup = true }
                    .accessibilityIdentifier("start-restore")
            }
            .disabled(isWorking)
        }
        .fileImporter(isPresented: $isPickingBackup, allowedContentTypes: [.daijinBackup]) { result in
            switch result {
            case .success(let url): model.openBackup(url)
            case .failure: model.problem = "That file couldn’t be opened. Try again."
            }
        }
    }
}

/// A town, and in the two cities with a list their best known places to tick. Ticked ones are "Want to go" and
/// never a visit: only a photo or a payment makes one of those.
private struct FirstPlaces: View {
    @Environment(AppModel.self) private var model
    @State private var town = City.chennai.town
    @State private var isPickingTown = false
    @State private var chosen: [SeedPlace] = []
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isWorking = false

    private static let shown = 14

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                if !typeSize.isAccessibilitySize {
                    CatView(pose: town.city == .chennai ? .chennai : town.city == .bengaluru ? .bengaluru : .pickPlaces)
                        .id(town.city)
                        .transition(.opacity)
                        .frame(maxWidth: .infinity)
                        .frame(height: 128)
                        .motion(Motion.move, value: town.city)
                }
                Text("Where do you want to go?")
                    .type(.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // Neither is chosen while it is another town.
                Picker("City", selection: Binding<City?> { town.city } set: { if let city = $0 { town = city.town } }) {
                    ForEach(City.allCases) { Text($0.name).tag(City?.some($0)) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("start-city")
                Button { isPickingTown = true } label: {
                    if town.city == nil { ChoiceRow(name: town.name, isChosen: true).contentShape(.rect) } else { ActionRow(symbol: "magnifyingglass", title: "Another town") }
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Finds any town in India")
                .accessibilityIdentifier("start-town")
                VStack(spacing: 0) {
                    ForEach(places) { row($0) }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .bottomAction {
            WideButton(chosen.isEmpty ? "Open my map" : "Add \(chosen.count) to my map") {
                isWorking = true
                Task {
                    await model.startPersonal(in: town, saving: chosen.map { $0.place(now: .now) })
                    isWorking = false
                }
            }
            .disabled(isWorking)
            .padding(.bottom, Space.small)
            .accessibilityIdentifier("start-open")
        }
        .sensoryFeedback(Haptic.selection, trigger: chosen)
        .sheet(isPresented: $isPickingTown) { TownPicker(chosen: town.id) { town = $0 } }
        .task { await model.loadAtlas() }
        #if DEBUG
        .onAppear {
            guard StartDebug.screen == "town", !StartDebug.isTownSpent else { return }
            StartDebug.isTownSpent = true
            isPickingTown = true
        }
        .task {
            guard let name = StartDebug.town else { return }
            await model.loadAtlas()
            if let asked = model.atlas.towns(in: "IN", matching: name).first { town = asked }
        }
        #endif
    }

    private var places: [SeedPlace] {
        guard let city = town.city else { return [] }
        return Array(model.catalogue.places(in: city).filter { !$0.isChain }.sorted { ($1.score, $0.id) < ($0.score, $1.id) }.prefix(Self.shown))
    }

    private func row(_ place: SeedPlace) -> some View {
        let isChosen = chosen.contains(place)
        return Button {
            if isChosen { chosen.removeAll { $0 == place } } else { chosen.append(place) }
        } label: {
            HStack(spacing: Space.small) {
                PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood)
                Image(systemName: isChosen ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(isChosen ? Color.primary : Color.secondaryInk)
                    .swapsSymbol(isChosen)
                    .frame(width: Row.iconWidth)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("start-place")
    }
}

/// Any town in India, by name.
private struct TownPicker: View {
    var chosen: Town.ID
    var onPick: (Town) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let towns = model.atlas.towns(in: "IN", matching: text)
        NavigationStack {
            Page {
                ForEach(towns) { town in
                    Button {
                        onPick(town)
                        dismiss()
                    } label: {
                        ChoiceRow(name: town.name, isChosen: town.id == chosen).contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(town.id == chosen ? .isSelected : [])
                    .accessibilityIdentifier("town")
                }
            }
            .overlay {
                if towns.isEmpty { Text("No towns found").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("towns-none") }
            }
            .navigationTitle("Town")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("town-close")
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town")
            .autocorrectionDisabled()
            .task { await model.loadAtlas() }
        }
        .presentationDetents([.large])
    }
}

#if DEBUG
/// Debug launch arguments for the first launch, without tapping there: `-startScreen places`,
/// or `town` for the search of towns. `-startTown Pune` has that one chosen.
private enum StartDebug {
    static var isTownSpent = false
    static var screen: String? { UserDefaults.standard.string(forKey: "startScreen") }
    static var town: String? { UserDefaults.standard.string(forKey: "startTown") }
}
#endif
