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
    @Environment(AppModel.self) private var app
    @State private var sharing = SocialModel.Sharing.off

    private struct Key: Equatable {
        var visit: Visit
        var revision: Int
    }

    var body: some View {
        // The stack is there before the words are, for the task to run.
        VStack(spacing: 0) { SharingWords(sharing: sharing, saysShared: true).padding(.top, Space.half) }
            .task(id: Key(visit: visit, revision: app.social.revision)) { sharing = await app.social.sharing(of: visit) }
    }
}

/// The line itself, for a state already known.
struct SharingWords: View {
    var sharing: SocialModel.Sharing
    /// Says "Friends see this" when nobody left a paw yet. Not needed where
    /// everything on the page is shared.
    var saysShared = false
    @Environment(AppModel.self) private var app

    var body: some View {
        if let line {
            Label {
                Text(line.words).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: line.symbol)
            }
            .type(.sub)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sharing")
        }
    }

    private var line: (symbol: String, words: String)? {
        switch sharing {
        case .off: nil
        case .onlyYou: ("lock", "Only you")
        case .notShared: ("person.2.slash", "Not shared")
        case .sending: ("clock", "Waiting to be sent")
        case .waiting(let time): ("clock", "Friends see this from \(time.formatted(date: .omitted, time: .shortened))")
        case .removing: ("clock", "Being taken back")
        case .shared(let paws):
            if paws.isEmpty {
                saysShared ? ("person.2", "Friends see this") : nil
            } else {
                ("pawprint", "\(paws.formatted(.list(type: .and))) left a paw")
            }
        }
    }
}
