import DaijinCore
import SwiftUI

/// The first launch: what this is, then a town, a few places in it and the
/// reminder, so that the map opens on something of the user's own. Every page
/// has one plain way on.
struct GetStartedView: View {
    @Environment(AppModel.self) private var model
    @State private var start = FirstStart()
    @State private var isWorking = false
    @State private var isPickingBackup = false

    var body: some View {
        NavigationStack(path: $start.path) {
            welcome
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: FirstStart.Step.self) { step in
                    switch step {
                    case .town: StartTown(start: start)
                    case .places: StartPlaces(start: start)
                    case .reminder: StartReminder(start: start)
                    }
                }
        }
        .onAppear { if model.skipsWelcome, start.path.isEmpty { start.path = [.town] } }
        // Read while the first page is looked at, so the next ones stand whole.
        .task {
            await model.loadAtlas()
            await model.loadCatalogue()
            #if DEBUG
            StartDebug.apply(to: start, in: model)
            #endif
        }
    }

    private var welcome: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                Loop()
                Text("A map of where you eat")
                    .type(.display)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(Space.page)
        }
        .pageGround()
        .bottomAction {
            VStack(spacing: Space.small) {
                WideButton("Start") { start.path = [.town] }
                    .accessibilityIdentifier("start-personal")
                QuietButton("Try with sample data") {
                    isWorking = true
                    Task {
                        await model.startWithDemo()
                        isWorking = false
                    }
                }
                .accessibilityIdentifier("start-demo")
                QuietButton("Restore a backup") { isPickingBackup = true }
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

/// What Daijin does, over and over: the cat pays, takes a photo, and there is a
/// pin. The words for it stand below, and the ones it is at are the dark ones.
private struct Loop: View {
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let steps: [(art: CatArt, words: String)] = [(.wallet, "Pay,"), (.camera, "take a photo,"), (.pin, "it’s on your map")]

    private var stands: Bool { reduceMotion || !UIView.areAnimationsEnabled }

    var body: some View {
        VStack(spacing: Space.medium) {
            ZStack {
                if stands {
                    CatView(pose: .welcome)
                } else {
                    CatView(pose: Self.steps[step].art).id(step).fades()
                }
            }
            .frame(maxWidth: 320)
            .frame(height: 240)
            Text("\(words(0)) \(words(1)) \(words(2))")
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Pay, take a photo, it’s on your map")
        }
        .motion(Motion.fade, value: step)
        .task {
            guard !stands else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(1_700)) } catch { return }
                step = (step + 1) % Self.steps.count
            }
        }
    }

    private func words(_ index: Int) -> Text {
        Text(Self.steps[index].words).foregroundStyle(stands || index == step ? Color.primary : Color.secondaryInk)
    }
}

/// What the user said so far on the way to their first map. Nothing is kept
/// until the map opens.
@Observable
final class FirstStart {
    enum Step: Hashable { case town, places, reminder }

    var path: [Step] = []
    private(set) var town: Town?
    /// Added by the user, as no list has them.
    private(set) var added: [Place] = []
    private(set) var wanted: [Place] = []
    var tracksMoney = false
    private(set) var isOpening = false

    func pick(_ town: Town) {
        if self.town?.id != town.id {
            added = []
            wanted = []
        }
        self.town = town
        path = [.town, .places]
    }

    func wants(_ place: Place) -> Bool { wanted.contains { $0.id == place.id } }

    func toggle(_ place: Place) {
        if wants(place) { wanted.removeAll { $0.id == place.id } } else { wanted.append(place) }
    }

    /// Found by search.
    func add(_ place: Place, isListed: Bool) {
        if !isListed, !added.contains(where: { $0.id == place.id }) { added.append(place) }
        if !wants(place) { wanted.append(place) }
    }

    /// The end of it: the map opens with what was picked.
    func open(in app: AppModel, reminding: Bool) async {
        guard !isOpening, let town else { return }
        isOpening = true
        defer { isOpening = false }
        if reminding { await SystemQuestion.during { await app.capture.setReminder(true) } }
        if tracksMoney { app.preferences.money = .on }
        await app.startPersonal(in: town, saving: wanted)
    }
}

#if DEBUG
/// Debug launch arguments for the first launch, without tapping there:
/// `-startScreen town`, `places` or `reminder`, with `-startTown Pune` for the town.
private enum StartDebug {
    private static var isSpent = false

    static func apply(to start: FirstStart, in model: AppModel) {
        guard !isSpent, let screen = UserDefaults.standard.string(forKey: "startScreen") else { return }
        isSpent = true
        guard screen != "town" else { return start.path = [.town] }
        let name = UserDefaults.standard.string(forKey: "startTown") ?? "Chennai"
        guard let town = model.atlas.towns(in: "IN", matching: name).first else { return }
        start.pick(town)
        if screen == "reminder" { start.path = [.town, .places, .reminder] }
    }
}
#endif
