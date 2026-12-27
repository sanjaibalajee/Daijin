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
        VStack(spacing: 0) { SharingWords(sharing: sharing, visit: visit, isClose: visit.audience == .closeFriends, saysShared: true, leave: leave).padding(.top, Space.half) }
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
    /// The journal's visit, to change it where the server refused it.
    var visit: Visit?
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
        } else if case .refused = sharing, let line, let visit {
            RefusedMenu(visit: visit) { label(line) }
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
        case .refused(let hasEarlier): ("exclamationmark.circle", hasEarlier ? "Your change couldn’t be shared" : "Couldn’t be shared")
        case .hidden: ("eye.slash", "Hidden after reports")
        case .suspended: ("eye.slash", "Not shown while suspended")
        case .shared(let paws):
            if paws.isEmpty {
                saysShared ? (isClose ? "heart" : "person.2", "\(friends) see this") : nil
            } else {
                ("pawprint", "\(paws.map(\.firstName).formatted(.list(type: .and))) left a paw")
            }
        }
    }
}

/// The line of a visit the server refused, which offers what may help.
private struct RefusedMenu<Words: View>: View {
    var visit: Visit
    @ViewBuilder var words: Words
    @State private var isEditing = false

    var body: some View {
        Menu {
            RefusedActions(visit: visit, isEditing: $isEditing)
        } label: {
            words
        }
        .buttonStyle(PressableStyle())
        .padding(.vertical, -Space.row)
        .accessibilityHint("Offers to change it or to try again")
        .accessibilityIdentifier("sharing-refused")
        .sheet(isPresented: $isEditing) { RefusedNoteSheet(visit: visit) }
    }
}

/// Other words, or the same visit once more. For any menu about the visit; the
/// page with the menu presents `RefusedNoteSheet`.
struct RefusedActions: View {
    var visit: Visit
    @Binding var isEditing: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Change what you had", systemImage: "pencil") { isEditing = true }
            .accessibilityIdentifier("sharing-edit")
        Button("Try again", systemImage: "arrow.clockwise") { Task { await app.social.retry(visit.id) } }
            .accessibilityIdentifier("sharing-retry")
    }
}

/// What the user had, in other words. Saved, the visit goes to friends again.
struct RefusedNoteSheet: View {
    var visit: Visit
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var note: String
    @State private var isSaving = false
    @FocusState private var isWriting: Bool

    init(visit: Visit) {
        self.visit = visit
        _note = State(initialValue: visit.note)
    }

    var body: some View {
        NavigationStack {
            Page {
                TextField("What did you have?", text: $note, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($isWriting)
                    .padding(.vertical, Space.row)
                    .onChange(of: note) { tidy() }
                    .accessibilityIdentifier("refused-note")
            }
            .background(Color.ground)
            .navigationTitle("What you had")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(isSaving || text == visit.note)
                        .accessibilityIdentifier("refused-save")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isWriting = true }
        .presentsProblems()
    }

    private var text: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// One line, however it wraps.
    private func tidy() {
        if note.contains(where: \.isNewline) { note = note.split(whereSeparator: \.isNewline).joined(separator: " ") }
        if note.count > VisitUpload.noteLimit { note = String(note.prefix(VisitUpload.noteLimit)) }
    }

    private func save() {
        isSaving = true
        Task {
            if await app.setNote(text, for: visit.id) { dismiss() }
            isSaving = false
        }
    }
}
