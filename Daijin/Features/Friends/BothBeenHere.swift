import DaijinCore
import SwiftUI

/// "You and Asha have both been here", for a place's page, which opens their
/// photos of it. Shows nothing while signed out, and where no friend has been.
///
/// Put it under another view in a stack without spacing: it brings its own room
/// above, and takes none while it has nothing to say.
struct BothBeenHere: View {
    var place: Place
    /// Whether the user has been there too. If not, it is the friend who has.
    var isVisited = true
    @Environment(AppModel.self) private var app
    @State private var companions: [PlaceCompanion] = []
    @State private var visits: [FeedItem] = []
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    private struct Key: Equatable {
        var place: Place.ID
        var revision: Int
    }

    var body: some View {
        // Not a `Group`: with nothing in it, the task below would never run.
        VStack(spacing: 0) {
            if !companions.isEmpty {
                let all = app.viewed(visits)
                Button { if let first = all.first { viewing = PhotoViewing(photos: all, first: first.id) } } label: {
                    HStack(spacing: Space.row) {
                        PersonMarks(companions.map(\.profile))
                        Text(words).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                .allowsHitTesting(!all.isEmpty)
                // Whichever photo is in front goes back into this line.
                .photoSource(viewing?.front ?? all.first?.id ?? Visit.ID("none"), in: photos)
                .padding(.top, Space.small)
                .accessibilityElement(children: .combine)
                .accessibilityHint(all.isEmpty ? "" : "Opens their photos")
                .accessibilityIdentifier("both-been-here")
            }
        }
        .photoViewer($viewing, in: photos)
        .task(id: Key(place: place.id, revision: app.social.revision)) {
            let visits = await app.social.friendVisits(at: place)
            companions = await app.social.companions(at: place)
            self.visits = visits
        }
    }

    private var words: String {
        let names = companions.map(\.profile.firstName)
        guard isVisited else {
            let who = names.count > 2 ? "\(names[0]) and \(names.count - 1) friends" : names.formatted(.list(type: .and))
            return "\(who) \(names.count == 1 ? "has" : "have") been here"
        }
        return switch names.count {
        case 1: "You and \(names[0]) have both been here"
        case 2: "You, \(names[0]) and \(names[1]) have all been here"
        default: "You and \(names.count) friends have been here"
        }
    }
}
