import DaijinCore
import SwiftUI

/// Where the user lives: found by itself, one of the big cities, or any town in
/// India by its name. Nothing is chosen for them.
struct StartTown: View {
    var start: FirstStart
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var search = Search.waiting
    @State private var isPickingTown = false

    private enum Search { case waiting, looking, failed }

    private static let shown = 12

    /// Looking for the user is no way on any more.
    private var isLost: Bool { search == .failed || model.locator.access == .refused }

    var body: some View {
        StartPage(title: "Where do you eat?", art: .map) {
            // Whoever has seen the sample starts here, past the page that says it.
            if model.skipsWelcome, let handle = model.invitation {
                Text("@\(handle) invited you").type(.sub).accessibilityIdentifier("start-invited")
            }
            if search == .failed {
                Text("Daijin couldn’t find you. Pick your town.").type(.sub).accessibilityIdentifier("start-lost").fades()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 140), spacing: Space.small)], spacing: Space.small) {
                ForEach(model.atlas.towns(in: "IN").prefix(Self.shown)) { town in
                    Button { start.pick(town) } label: { Text(town.name).fontWeight(.semibold).frame(maxWidth: .infinity) }
                        .buttonStyle(.quietCapsule)
                        .accessibilityIdentifier("start-city")
                }
            }
            if !isLost {
                Button { isPickingTown = true } label: { ActionRow(symbol: "magnifyingglass", title: "Another town") }
                    .buttonStyle(PressableStyle())
                    .accessibilityHint("Finds any town in India")
                    .accessibilityIdentifier("start-town")
            }
        } actions: {
            if isLost {
                WideButton("Search for my town") { isPickingTown = true }.accessibilityIdentifier("start-town")
            } else {
                WideButton("Use where I am", isBusy: search == .looking) { Task { await locate() } }.accessibilityIdentifier("start-locate")
            }
        }
        .motion(Motion.fade, value: isLost)
        .sheet(isPresented: $isPickingTown) { TownFinder(chosen: start.town?.id) { start.pick($0) } }
    }

    private func locate() async {
        guard search != .looking else { return }
        search = .looking
        let here = await model.locator.about()
        await model.loadAtlas()
        // Somebody who tapped a city meanwhile is on the next page.
        guard start.path.last == .town else { return search = .waiting }
        guard let town = here.flatMap(model.atlas.town(at:)) else {
            search = model.locator.access == .refused ? .waiting : .failed
            return
        }
        search = .waiting
        start.pick(town)
    }
}

/// A few places everybody there knows, to put on the map with one tap, and
/// search for every other one.
struct StartPlaces: View {
    var start: FirstStart
    @Environment(AppModel.self) private var model
    @State private var isSearching = false
    @State private var picks = 0

    private static let shown = 8

    private var listed: [Place] {
        guard let city = start.town?.city else { return [] }
        return model.catalogue.places(in: city).filter { !$0.isChain }
            .sorted { ($1.score, $0.id) < ($0.score, $1.id) }
            .prefix(Self.shown).map { $0.place(now: .now) }
    }

    var body: some View {
        let listed = listed, isEmpty = listed.isEmpty && start.added.isEmpty
        StartPage(title: listed.isEmpty ? "Add a place you love" : "Where do you want to go?", art: start.town.map { CatArt(in: $0.id) } ?? .anyTown) {
            if isEmpty, let town = start.town { Text("Your map starts in \(town.name)").type(.sub) }
            VStack(alignment: .leading, spacing: Space.small) {
                ForEach(start.added + listed) { row($0) }
                if !isEmpty {
                    Button { isSearching = true } label: { ActionRow(symbol: "magnifyingglass", title: "Another place") }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("start-find")
                }
            }
        } actions: {
            if isEmpty {
                WideButton("Find a place") { isSearching = true }.accessibilityIdentifier("start-find")
                QuietButton("Skip") { next() }.accessibilityIdentifier("start-next")
            } else {
                WideButton("Next") { next() }.accessibilityIdentifier("start-next")
            }
        }
        .motion(Motion.move, value: start.added.map(\.id))
        .sensoryFeedback(Haptic.selection, trigger: picks)
        .sheet(isPresented: $isSearching) {
            let town = start.town
            PlacePicker(title: "Add a place", city: town?.city, town: town?.city == nil ? town : nil, kind: .personal, near: town?.centre) { place in
                start.add(place, isListed: listed.contains { $0.id == place.id })
                picks += 1
            }
        }
    }

    private func next() { start.path = [.town, .places, .reminder] }

    private func row(_ place: Place) -> some View {
        let isOn = start.wants(place)
        return Button {
            start.toggle(place)
            picks += 1
        } label: {
            HStack(spacing: Space.medium) {
                PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood, tint: place.category.tint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isOn ? "bookmark.fill" : "bookmark")
                    .swapsSymbol(isOn)
                    .foregroundStyle(isOn ? Color.persimmon : .secondaryInk)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Want to go")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("start-want")
    }
}

/// What brings the photos: a reminder after paying, in one tap. Spending is
/// there for whoever wants it.
struct StartReminder: View {
    @Bindable var start: FirstStart
    @Environment(AppModel.self) private var model

    var body: some View {
        StartPage(title: "Get asked after you pay", art: .wallet) {
            Text("So the photo is taken before the plate is empty.").type(.sub)
            Toggle(isOn: $start.tracksMoney) { ActionRow(symbol: "indianrupeesign", title: "Track spending too") }
                .tint(Tint.leaf.color)
                .accessibilityIdentifier("start-money")
        } actions: {
            WideButton("Remind me") { start.path = [.town, .places, .reminder, .hearing] }
                .disabled(start.isOpening)
                .accessibilityIdentifier("start-remind")
            QuietButton("Not now") { Task { await start.open(in: model, reminding: false) } }
                .disabled(start.isOpening)
                .accessibilityIdentifier("start-open")
        }
    }
}

/// A reminder needs something that tells Daijin of a payment. Picked here, its
/// setup comes up over the map.
struct StartHearing: View {
    var start: FirstStart
    @Environment(AppModel.self) private var model

    var body: some View {
        StartPage(title: "What tells Daijin you paid?", art: .receipt) {
            HearingChoice { open(setting: $0) }.disabled(start.isOpening)
        } actions: {
            QuietButton("Later") { open(setting: nil) }
                .disabled(start.isOpening)
                .accessibilityIdentifier("start-later")
        }
    }

    private func open(setting way: HearingWay?) { Task { await start.open(in: model, reminding: true, setting: way) } }
}

/// How each of these pages stands: the cat, a question, and the way on below.
private struct StartPage<Content: View, Actions: View>: View {
    var title: String
    var art: CatArt
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                if !typeSize.isAccessibilitySize {
                    CatView(pose: art).frame(maxWidth: .infinity).frame(height: 128)
                }
                Text(title)
                    .type(.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .pageGround()
        .navigationBarTitleDisplayMode(.inline)
        .bottomAction { VStack(spacing: Space.half) { actions } }
    }
}
