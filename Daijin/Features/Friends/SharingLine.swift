import DaijinCore
import SwiftUI

/// Who sees one of the user's own visits, on one quiet line: only you, not
/// shared, waiting until a time, or shared and who left a paw.
///
/// For a visit's own page. It reads what it needs by itself, keeps up with
/// changes, and shows nothing while nobody is signed in to Friends. Put it under
/// the visit's lines in a stack without spacing: it brings its own room above.
struct SharingLine: View {
    var visit: Visit
    /// Closes the page this is on, where it is a sheet, before a friend's page opens.
    var leave: () -> Void = {}
    @Environment(AppModel.self) private var app
    @State private var sharing = SocialModel.Sharing.off
    /// Counts the times somebody's new paw came to be seen.
    @State private var arrivals = 0

    private struct Key: Equatable {
        var visit: Visit
        var revision: Int
    }

    var body: some View {
        // The stack is there before the words are, for the task to run.
        VStack(spacing: 0) { SharingWords(sharing: sharing, isClose: visit.audience == .closeFriends, saysShared: true, leave: leave).padding(.top, Space.half) }
            .pawsWalkIn(arrivals)
            .task(id: Key(visit: visit, revision: app.social.revision)) {
                let now = await app.social.sharing(of: visit)
                guard !Task.isCancelled else { return }
                if case .shared(let paws) = now, !app.social.look(at: paws, on: visit.id).isEmpty { arrivals += 1 }
                sharing = now
            }
    }
}

/// The line itself, for a state already known.
struct SharingWords: View {
    var sharing: SocialModel.Sharing
    /// Only close friends see it.
    var isClose = false
    /// Says "Friends see this" when nobody left a paw yet. Not needed where
    /// everything on the page is shared.
    var saysShared = false
    var leave: () -> Void = {}
    @Environment(AppModel.self) private var app

    var body: some View {
        if case .shared(let people) = sharing, let line, let first = people.first {
            // The names lead to who they are.
            Group {
                if people.count == 1 {
                    Button { open(first) } label: { label(line) }
                } else {
                    Menu {
                        ForEach(people) { person in Button(person.displayName) { open(person) } }
                    } label: {
                        label(line)
                    }
                }
            }
            .buttonStyle(PressableStyle())
            // As easy to hit as a row, and no taller than its words.
            .padding(.vertical, -Space.row)
            .accessibilityHint(people.count == 1 ? "Opens their page" : "Opens one of their pages")
            .accessibilityIdentifier("sharing")
        } else if let line {
            label(line)
                .padding(.vertical, -Space.row)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sharing")
        }
    }

    private func label(_ line: (symbol: String, words: String)) -> some View {
        Label {
            Text(line.words).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: line.symbol)
        }
        .type(.sub)
        .padding(.vertical, Space.row)
        .contentShape(.rect)
    }

    private func open(_ person: SocialProfile) {
        leave()
        app.social.show(person)
    }

    private var line: (symbol: String, words: String)? {
        let friends = isClose ? "Close friends" : "Friends"
        return switch sharing {
        case .off: nil
        case .onlyYou: ("lock", "Only you")
        case .notShared: ("person.2.slash", "Not shared")
        case .sending: ("clock", "Waiting to be sent")
        case .waiting(let time): ("clock", "\(friends) see this from \(time.formatted(date: .omitted, time: .shortened))")
        case .removing: ("clock", "Being taken back")
        case .shared(let paws):
            if paws.isEmpty {
                saysShared ? (isClose ? "heart" : "person.2", "\(friends) see this") : nil
            } else {
                ("pawprint", "\(paws.map(\.firstName).formatted(.list(type: .and))) left a paw")
            }
        }
    }
}
