import DaijinCore
import SwiftUI

/// The place the cat picked from "Want to go", and why.
struct CatPick: Equatable {
    var place: Place.ID
    /// "Asha loves it"
    var why: String
    /// There is another one to show.
    var hasMore: Bool
}

extension MapModel {
    /// How long the cat looks around: once through its drawings.
    private static let look: Duration = .milliseconds(1_600)

    /// The cat gets up, looks around, and the map flies to a place the user
    /// wants to go to, with its sheet open at half height.
    func letTheCatPick() {
        close()
        dropPick()
        picking = Task {
            canvas.letCatOut(true)
            isCatLooking = true
            // Also when it is called off: the cat always goes back to its place.
            defer {
                isCatLooking = false
                canvas.letCatOut(false)
            }
            try? await Task.sleep(for: UIAccessibility.isReduceMotionEnabled ? .milliseconds(500) : Self.look)
            guard !Task.isCancelled else { return }
            await showNextPick()
        }
    }

    /// The next one, without another look around.
    func pickAnother() {
        picking?.cancel()
        picking = Task { await showNextPick() }
    }

    /// The user went somewhere else.
    func dropPick() {
        picking?.cancel()
        picking = nil
        catPick = nil
    }

    private func showNextPick() async {
        guard let app, let journal = app.journal else { return }
        do {
            let all = try await journal.wantedPlaces()
            // In this city. With nothing left to go to here, in the other.
            let local = all.filter { $0.place.city == city }, wanted = local.isEmpty ? all : local
            let visits = try await journal.visits(), places = try await journal.places()
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            guard let id = catPicks.next(from: wanted.map(\.id)), let chosen = wanted.first(where: { $0.id == id }) else { return }
            let reason = CatPickReason.best(
                for: chosen, here: here, friends: await friends(at: chosen.place), visits: visits, places: places, now: app.now
            )
            guard !Task.isCancelled else { return }
            show(chosen.place)
            // Showing a place forgets the pick before it.
            catPick = CatPick(place: id, why: reason.words(now: app.now, calendar: app.calendar), hasMore: wanted.count > 1)
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your saved places couldn’t be loaded. Unlock your iPhone and try again."
        }
    }

    /// What friends have to do with a place. Nothing of a muted one is said.
    private func friends(at place: Place) async -> [CatPickReason.Friend] {
        guard let social = app?.social else { return [] }
        let visited = Dictionary(await social.companions(at: place).map { ($0.id, $0.visitCount) }, uniquingKeysWith: max)
        var friends: [CatPickReason.Friend] = []
        for friend in social.friends where !social.isMuted(friend.id) {
            let isFavourite = await social.favourites(of: friend.id).contains { $0.isSame(as: place) }
            guard isFavourite || visited[friend.id] != nil else { continue }
            friends.append(.init(name: friend.firstName, visitCount: visited[friend.id] ?? 0, isFavourite: isFavourite))
        }
        return friends
    }
}

/// The cat out on the map, looking for a place. It takes no touches: the map
/// can be moved meanwhile.
struct CatLooking: View {
    var isOut: Bool

    var body: some View {
        ZStack {
            if isOut { CatMotion(.lookAround).frame(width: 148).fades() }
        }
        .motion(Motion.fade, value: isOut)
        .allowsHitTesting(false)
    }
}

/// Why the cat picked this place, and the way to the next one.
struct CatPickLine: View {
    var pick: CatPick
    var another: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        line {
            HStack(spacing: Space.row) {
                Image(.Cat.sit).resizable().scaledToFit().frame(height: 40).accessibilityHidden(true)
                Text(pick.why).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cat-pick-why")
            if pick.hasMore {
                Button("Another", action: another)
                    .buttonStyle(.quietCapsule)
                    .fontWeight(.medium)
                    .accessibilityHint("Shows another place you want to go to")
                    .accessibilityIdentifier("cat-pick-another")
            }
        }
    }
}
