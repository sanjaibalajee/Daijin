import DaijinCore
import SwiftUI

/// Leaving one line at a place for one friend, who can read it once they have
/// been there.
struct NewNotePage: View {
    var spot: TogetherPlace
    /// Whom it is for, where that was clear before.
    var chosen: SocialProfile.ID?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reader: [SocialProfile.ID] = []
    @State private var text = ""
    @State private var isSending = false
    @State private var isLeft = false
    /// It goes up once there is a connection.
    @State private var isWaiting = false
    /// Said the first time only.
    @State private var explains = false
    @FocusState private var isWriting: Bool

    private var friend: SocialProfile? { app.social.friends.first { reader.contains($0.id) } }
    private var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var name: String { friend?.firstName ?? "Your friend" }

    var body: some View {
        let facts = app.social.facts(SharedSpot(spot))
        ZStack {
            if isLeft {
                CatPage(line: isWaiting ? "\(name) gets it once you’re online" : "\(name) hears about it in two hours", pose: .letter) {
                    WideButton("Done") { dismiss() }.accessibilityIdentifier("note-done")
                }
                // A page of its own, so its name doesn't replace the button's.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("note-left")
                .fades()
            } else {
                form(facts).fades()
            }
        }
        .motion(Motion.move, value: isLeft)
        .pageGround()
        .navigationTitle("Leave a note")
        .navigationBarTitleDisplayMode(.inline)
        .hasClose { dismiss() }
        .sensoryFeedback(Haptic.saved, trigger: isLeft)
        .onAppear {
            explains = app.social.keeper.explainsNotes(inSample: app.isDemo)
            if reader.isEmpty {
                if let chosen { reader = [chosen] } else if app.social.shownFriends.count == 1 { reader = app.social.shownFriends.map(\.id) }
            }
        }
        .task { await app.social.lookUp(spot.applePlaceID) }
    }

    private func form(_ facts: SpotFacts) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                // Makes way for the keyboard, and for large words.
                if !isWriting, !typeSize.isAccessibilitySize {
                    CatView(pose: .letter).frame(width: 148).frame(maxWidth: .infinity).fades()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(facts.name).type(.display).shrinksToFit(.display, lines: 2).accessibilityAddTraits(.isHeader)
                    Facts([facts.area]).type(.sub)
                }
                FriendCircles(friends: app.social.shownFriends, chosen: $reader, most: 1)
                VStack(alignment: .leading, spacing: Space.small) {
                    TextField(friend.map { "A line for \($0.firstName)" } ?? "One line", text: $text, axis: .vertical)
                        .type(.title)
                        .lineLimit(1...6)
                        .focused($isWriting)
                        .submitLabel(.done)
                        .onChange(of: text) { tidy() }
                        .accessibilityIdentifier("note-text")
                    let left = LeftNote.textLimit - ServerText.length(text)
                    if left <= 20 { Text("\(left) left").type(.sub).monospacedDigit() }
                }
                if explains {
                    Text("It opens once \(friend?.firstName ?? "your friend") has been there.").type(.sub).accessibilityIdentifier("note-how")
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .motion(Motion.move, value: isWriting)
        }
        .scrollDismissesKeyboard(.interactively)
        .bottomAction {
            WideButton(friend.map { "Leave it for \($0.firstName)" } ?? "Choose a friend", isBusy: isSending) { leave() }
                .disabled(friend == nil || line.isEmpty)
                .accessibilityIdentifier("note-leave")
        }
    }

    /// One line, however it wraps. The return key says done.
    private func tidy() {
        if text.contains(where: \.isNewline) {
            text = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            isWriting = false
        }
        if !ServerText.fits(text, LeftNote.textLimit) { text = ServerText.shortened(text, to: LeftNote.textLimit) }
    }

    private func leave() {
        guard let friend, !line.isEmpty, !isSending else { return }
        isSending = true
        isWriting = false
        Task {
            let delivery = await app.social.leaveNote(line, for: friend.id, at: spot)
            if delivery.isKept {
                isWaiting = delivery == .waiting
                app.social.keeper.didExplainNotes(inSample: app.isDemo)
                isLeft = true
            }
            isSending = false
        }
    }
}

/// One note. Sealed, the cat holds the envelope and says who left it. Once the
/// user has been there it opens in front of them: the words come up out of the
/// envelope. One of the user's own shows its words, and only that it waits,
/// until its reader says thanks.
struct NotePage: View {
    var id: LeftNote.ID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The envelope was opened, now or earlier.
    @State private var hasOpened = false
    @State private var openings = 0
    @State private var thanks = 0
    @State private var isRemoving = false
    /// Thanks would tell of a visit that friends don't see.
    @State private var isAsking = false
    /// Kept while its report is written: reported, the note is gone from here at once.
    @State private var reported: NoteItem?
    @State private var spotShown: SharedSpot?

    private var note: NoteItem? {
        let box = app.social.notes
        return (box.sealed + box.opened + box.left).first { $0.id == id }
    }

    var body: some View {
        let note = note
        ZStack {
            if let note {
                page(note)
            } else if app.social.me != nil {
                CatNote("This note is no longer there", .goodbye, width: 200)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("note-gone")
            }
        }
        .pageGround()
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        // Who left it, or what it says, is the heading.
        .toolbar(removing: .title)
        .hasClose { dismiss() }
        .toolbar { if let note { ToolbarItem(placement: .topBarTrailing) { menu(note) } } }
        .bottomAction { VStack(spacing: 0) { if let note { action(note) } } }
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .sheet(item: $reported) { note in ReportSheet(profile: note.person, line: .note(note.id)) { dismiss() } }
        .sensoryFeedback(Haptic.stamp, trigger: openings)
        .sensoryFeedback(Haptic.cat, trigger: thanks)
        .onAppear {
            // Seen before, it lies there open.
            if app.social.keeper.read(inSample: app.isDemo).contains(id) { hasOpened = true }
        }
        .task(id: note?.text) { await open() }
        .task { await app.social.lookUp(note?.spot.applePlaceID) }
    }

    /// The user's own never had to be opened, and one they gave thanks for was.
    private func isOpen(_ note: NoteItem) -> Bool { hasOpened || note.isMine || note.state == .thanked }

    /// After the envelope was there to be seen.
    private func open() async {
        guard let note, !note.isMine, note.state != .sealed, let text = note.text, !isOpen(note) else { return }
        do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
        withAnimation(Motion.gentle(Motion.arrive, reduceMotion: reduceMotion)) { hasOpened = true }
        openings += 1
        app.social.keeper.markRead(id, inSample: app.isDemo)
        AccessibilityNotification.Announcement(text).post()
    }

    private func page(_ note: NoteItem) -> some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                if isOpen(note), let text = note.text {
                    Text(text)
                        .type(.display)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("note-words")
                        // Up out of the envelope the cat holds.
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.1, anchor: .bottom).combined(with: .opacity))
                }
                let isRead = !note.isMine && isOpen(note)
                // Large words need the room.
                if !isOpen(note) || !typeSize.isAccessibilitySize {
                    Group { if isRead { CatMotion(.heart) } else { CatView(pose: .letter) } }.frame(width: 200).id(isRead).fades()
                }
                about(note)
            }
            .padding(.horizontal, Space.page)
            .frame(maxWidth: 640)
        }
    }

    private func about(_ note: NoteItem) -> some View {
        let spot = SharedSpot(note.spot), facts = app.social.facts(spot)
        return VStack(spacing: Space.half) {
            Button { app.social.show(note.person) } label: {
                HStack(spacing: Space.row) {
                    PersonMark(note.person.displayName, picture: note.person.avatarPath)
                    Text(headline(note)).fontWeight(.semibold).multilineTextAlignment(.leading)
                }
                .frame(minHeight: Row.target)
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens their page")
            .accessibilityIdentifier("note-person")
            Button { if !app.showOnMap(spot) { spotShown = spot } } label: {
                Facts([facts.name, facts.area]).type(.sub).multilineTextAlignment(.center).frame(minHeight: Row.target)
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Shows the place on the map")
            .accessibilityIdentifier("note-place")
            if note.isMine, note.state != .thanked {
                Label(note.isWaiting ? "Not sent yet" : "Waiting there", systemImage: note.isWaiting ? "clock" : "envelope").type(.sub).accessibilityIdentifier("note-waiting")
            } else if note.state == .opening {
                Label("Its words are on their way", systemImage: "clock").type(.sub).accessibilityIdentifier("note-opening")
            }
        }
    }

    private func headline(_ note: NoteItem) -> String {
        let name = note.person.firstName
        if note.isMine { return note.state == .thanked ? "\(name) read your note" : "For \(name)" }
        return note.state == .sealed ? "\(name) left you a note here" : "From \(name)"
    }

    @ViewBuilder
    private func action(_ note: NoteItem) -> some View {
        if note.isMine {
            EmptyView()
        } else if note.state == .thanked {
            Label("You said thanks", systemImage: "pawprint.fill")
                .foregroundStyle(Color.secondaryInk)
                .frame(minHeight: Row.target)
                .fades()
                .accessibilityIdentifier("note-thanked")
        } else if note.state == .opened, isOpen(note) {
            WideButton("Say thanks") {
                Task { if await app.social.writerSeesVisit(opening: note) { thank() } else { isAsking = true } }
            }
            .fades()
            .accessibilityHint("Two hours from now \(note.person.firstName) learns that you read it, and so that you were here")
            .accessibilityIdentifier("note-thank")
            .confirmationDialog("Say thanks?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Say thanks") { thank() }
            } message: {
                Text("\(note.person.firstName) doesn’t see your visit here. Your thanks would tell them that you came.")
            }
        }
    }

    private func thank() {
        thanks += 1
        Task { await app.social.thank(for: id) }
    }

    private func menu(_ note: NoteItem) -> some View {
        Menu {
            if !note.isMine, note.text != nil {
                Button("Report this note", systemImage: "flag") { reported = note }.accessibilityIdentifier("note-report")
            }
            Button(note.isMine && note.state != .thanked ? "Take it back" : "Delete", systemImage: "trash", role: .destructive) { isRemoving = true }
                .accessibilityIdentifier("note-remove")
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More about this note")
        .accessibilityIdentifier("note-menu")
        .confirmationDialog(note.isMine && note.state != .thanked ? "Take back this note?" : "Delete this note?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button(note.isMine && note.state != .thanked ? "Take it back" : "Delete", role: .destructive) {
                Task { if await app.social.remove(id) { dismiss() } }
            }
        } message: {
            Text("It’s gone for both of you.")
        }
    }
}
