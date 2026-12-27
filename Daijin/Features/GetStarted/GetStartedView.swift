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
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: Space.large) {
                CatView(pose: .welcome).frame(maxWidth: 320)
                Text("A map of where you eat")
                    .type(.display)
                    .multilineTextAlignment(.center)
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.9 }
        }
        .scrollBounceBehavior(.basedOnSize)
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

/// A city, and its best known places to tick. Ticked ones are "Want to go" and
/// never a visit: only a photo or a payment makes one of those.
private struct FirstPlaces: View {
    @Environment(AppModel.self) private var model
    @State private var city = City.chennai
    @State private var chosen: [SeedPlace] = []
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isWorking = false

    private static let shown = 14

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                if !typeSize.isAccessibilitySize {
                    CatView(pose: city == .chennai ? .chennai : .bengaluru)
                        .id(city)
                        .transition(.opacity)
                        .frame(maxWidth: .infinity)
                        .frame(height: 128)
                        .motion(Motion.move, value: city)
                }
                Text("Where do you want to go?")
                    .type(.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Picker("City", selection: $city) {
                    ForEach(City.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("start-city")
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
                    await model.startPersonal(in: city, saving: chosen.map { $0.place(now: .now) })
                    isWorking = false
                }
            }
            .disabled(isWorking)
            .padding(.bottom, Space.small)
            .accessibilityIdentifier("start-open")
        }
        .sensoryFeedback(Haptic.selection, trigger: chosen)
    }

    private var places: [SeedPlace] {
        Array(model.catalogue.places(in: city).filter { !$0.isChain }.sorted { ($1.score, $0.id) < ($0.score, $1.id) }.prefix(Self.shown))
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
