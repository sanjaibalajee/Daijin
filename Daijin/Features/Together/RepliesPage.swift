import DaijinCore
import SwiftUI

/// The lines about one visit between the user and one friend: the photo and
/// its two lines, what was said, and a field. Nobody else sees any of it.
struct RepliesPage: View {
    var visitID: SharedVisit.ID
    /// Whose conversation it is, where the visit can have several.
    var person: SocialProfile?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var item: FeedItem?
    @State private var thread: ReplyThread?
    @State private var hasLoaded = false
    @State private var text = ""
    @State private var sent = 0
    @State private var reported: Reported?
    @State private var viewing: PhotoViewing?
    @FocusState private var isWriting: Bool
    @Namespace private var photos

    private struct Reported: Identifiable {
        var id: VisitReply.ID
    }

    /// With this much time between two lines, the second says when it was.
    private static let pause: TimeInterval = 3600

    /// On a friend's visit the user can begin. On their own they only answer.
    private var canWrite: Bool { thread != nil || item.map { !app.social.isMine($0) } == true }
    private var other: SocialProfile? { thread?.person ?? person ?? item?.author }
    private var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                if let item { visit(item) }
                if let thread {
                    lines(thread)
                } else if hasLoaded, canWrite, let other {
                    Text("Only \(other.firstName) sees what you write").type(.sub).accessibilityIdentifier("replies-empty")
                } else if hasLoaded {
                    CatNote("This conversation is no longer there", .goodbye)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("replies-gone")
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .motion(Motion.move, value: thread?.lines.map(\.id))
        }
        // The newest line stays in view, also above the keyboard.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await app.social.refresh() }
        // The answer comes in while the page is open.
        .watchesFriends()
        .pageGround(other.map { Tint(for: $0.displayName) })
        .navigationTitle(other?.firstName ?? "Replies")
        .navigationBarTitleDisplayMode(.inline)
        .hasClose { dismiss() }
        .bottomAction(floats: true) { VStack(spacing: 0) { if canWrite { field } } }
        .photoViewer($viewing, in: photos)
        .sheet(item: $reported) { reported in
            if let other { ReportSheet(profile: other, line: .reply(reported.id)) }
        }
        .sensoryFeedback(Haptic.cat, trigger: sent)
        .task(id: app.social.revision) { await load() }
    }

    private func load() async {
        let item = await app.social.item(visitID), threads = await app.social.replies(on: visitID)
        guard !Task.isCancelled else { return }
        self.item = item
        let found = person.map { person in threads.first { $0.person.id == person.id } } ?? threads.first
        let isFirst = !hasLoaded
        thread = found
        hasLoaded = true
        // An empty conversation is there to be begun.
        if isFirst, found == nil, canWrite { isWriting = true }
        if let found { await app.social.markSeen(found) }
        await app.social.lookUp(item?.applePlaceID)
    }

    // MARK: - What it is about

    private func visit(_ item: FeedItem) -> some View {
        let facts = app.social.facts(SharedSpot(item))
        return Button {
            let all = app.viewed([item])
            if let photo = all.first { viewing = PhotoViewing(photos: all, first: photo.id) }
        } label: {
            HStack(spacing: Space.row) {
                if let moment = app.social.moment(of: item) {
                    MomentPhoto(moment: moment, place: facts.name, radius: Radius.thumbnail).frame(width: 60).photoSource(item.photoID, in: photos)
                }
                VisitLines(name: facts.name, time: app.friendlyTime(item.visit.visitedAt), detail: [item.visit.note, facts.area])
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Opens the photo")
        .accessibilityIdentifier("replies-visit")
    }

    // MARK: - What was said

    private func lines(_ thread: ReplyThread) -> some View {
        VStack(alignment: .leading, spacing: Space.row) {
            ForEach(Array(thread.lines.enumerated()), id: \.element.id) { index, line in
                let before = index > 0 ? thread.lines[index - 1] : nil
                if before.map({ line.at.timeIntervalSince($0.at) > Self.pause }) ?? true {
                    Text(app.friendlyTime(line.at)).type(.stamp).foregroundStyle(Color.secondaryInk).frame(maxWidth: .infinity).padding(.top, Space.small)
                }
                ReplyLine(line: line, person: thread.person) {
                    Task { await app.social.removeReply(line.id) }
                } retry: {
                    Task { await app.social.retryReply(line.id) }
                } report: {
                    reported = Reported(id: line.id)
                }
                .fades()
            }
        }
    }

    // MARK: - Writing

    private var field: some View {
        HStack(alignment: .bottom, spacing: Space.small) {
            TextField(other.map { "Write to \($0.firstName)" } ?? "Write", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .focused($isWriting)
                .padding(.leading, Space.medium)
                .padding(.vertical, Space.row)
                .onChange(of: text) { if text.count > VisitReply.textLimit { text = String(text.prefix(VisitReply.textLimit)) } }
                .accessibilityIdentifier("reply-text")
            Button { send() } label: {
                Image(systemName: "arrow.up")
                    .fontWeight(.semibold)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(line.isEmpty ? Color.secondaryInk : Color.onAccent)
                    .frame(width: 34, height: 34)
                    .background(line.isEmpty ? Color.clear : Color.persimmon, in: .circle)
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(line.isEmpty)
            .motion(Motion.quick, value: line.isEmpty)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("reply-send")
        }
        .floatingSurface(in: .rect(cornerRadius: 24, style: .continuous))
    }

    private func send() {
        let words = line
        guard !words.isEmpty else { return }
        text = ""
        sent += 1
        Task {
            var delivery: SocialModel.Delivery?
            if let thread { delivery = await app.social.reply(words, in: thread) } else if let item { delivery = await app.social.reply(words, to: item) }
            switch delivery {
            // One the server refused stays above as not sent.
            case .sent?, .waiting?, .failed(.refused)?: break
            // Any other is gone from there. It goes back into the field, before what was typed since.
            case .failed?, nil: text = text.isEmpty ? words : "\(words) \(text)"
            }
        }
    }
}

/// One line in a bubble: a friend's on the left with their picture and in their
/// color, the user's own on the right.
private struct ReplyLine: View {
    var line: ReplyThread.Line
    var person: SocialProfile
    var remove: () -> Void
    var retry: () -> Void
    var report: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.small) {
            if line.isMine { Spacer(minLength: Space.extraLarge) } else { PersonMark(person.displayName, picture: person.avatarPath, side: 28) }
            VStack(alignment: line.isMine ? .trailing : .leading, spacing: Space.half) {
                Text(line.text)
                    .foregroundStyle(line.isMine ? Color.onAccent : Color.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, 10)
                    .background(line.isMine ? Color.persimmon : Tint(for: person.displayName).soft, in: .rect(cornerRadius: Radius.photo, style: .continuous))
                    .opacity(line.isNotSent ? 0.6 : 1)
                if line.isWaiting {
                    Label("Not sent yet", systemImage: "clock").type(.stamp).foregroundStyle(Color.secondaryInk)
                } else if line.isNotSent {
                    Label("Not sent", systemImage: "exclamationmark.circle").type(.stamp).foregroundStyle(Color.secondaryInk)
                    HStack(spacing: Space.small) {
                        Button("Try again", action: retry).buttonStyle(.quietCapsule).accessibilityIdentifier("reply-retry")
                        Button("Delete", role: .destructive, action: remove).buttonStyle(.quietCapsule).accessibilityIdentifier("reply-not-sent-delete")
                    }
                    .font(TextRole.sub.font)
                }
            }
            if !line.isMine { Spacer(minLength: Space.extraLarge) }
        }
        .contentShape(.rect)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc", action: copy).accessibilityIdentifier("reply-copy")
            if line.isMine {
                Button("Delete", systemImage: "trash", role: .destructive, action: remove).accessibilityIdentifier("reply-delete")
            } else {
                Button("Report", systemImage: "flag", action: report).accessibilityIdentifier("reply-report")
            }
        }
        .accessibilityElement(children: line.isNotSent ? .contain : .ignore)
        .accessibilityLabel("\(line.isMine ? "You" : person.firstName): \(line.text)")
        .accessibilityValue(line.isWaiting ? "Not sent yet" : line.isNotSent ? "Not sent" : "")
        .accessibilityAction(named: "Copy", copy)
        .accessibilityAction(named: line.isMine ? "Delete" : "Report") { if line.isMine { remove() } else { report() } }
        .accessibilityIdentifier(line.isMine ? "reply-mine" : "reply-theirs")
    }

    private func copy() { UIPasteboard.general.string = line.text }
}

/// A small dot for what wasn't looked at yet. Beside it VoiceOver has the words.
struct NewDot: View {
    var body: some View {
        Circle().fill(Color.persimmon).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

/// "Reply", beside the paw and the bookmark of a friend's visit.
struct ReplyButton: View {
    var item: FeedItem
    /// The place's name, for VoiceOver.
    var place: String
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?

    var body: some View {
        let new = app.social.unreadReplies(on: item.id)
        Button { page = .replies(item.id, with: item.author) } label: {
            Image(systemName: "bubble.left")
                .type(.title)
                .fontWeight(.regular)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(new > 0 ? Color.primary : Color.secondaryInk)
                .overlay(alignment: .topTrailing) { if new > 0 { NewDot().offset(x: 3, y: -2).fades() } }
                .motion(Motion.quick, value: new)
                .frame(minWidth: Row.target, minHeight: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .togetherSheet($page)
        .accessibilityLabel("Reply to \(item.author.firstName) about \(place)")
        .accessibilityValue(new > 0 ? "\(new) new" : "")
        .accessibilityIdentifier("reply")
    }
}

/// Under one of the user's own visits: who wrote about it, a row for each.
/// Nothing until somebody has.
struct RepliesSection: View {
    var visit: Visit.ID
    @Environment(AppModel.self) private var app
    @State private var threads: [ReplyThread] = []
    @State private var page: TogetherRoute?

    var body: some View {
        // The stack is there before the rows are, for the task to run.
        VStack(alignment: .leading, spacing: 0) {
            if !threads.isEmpty {
                Text("Replies").fontWeight(.semibold).frame(minHeight: Row.target).accessibilityAddTraits(.isHeader)
                ForEach(threads) { thread in
                    Button { page = .replies(thread.visitID, with: thread.person) } label: { row(thread) }
                        .buttonStyle(PressableStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(thread.unreadCount > 0 ? "\(thread.unreadCount) new" : "")
                        .accessibilityHint("Opens the conversation")
                        .accessibilityIdentifier("visit-replies")
                        .fades()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, threads.isEmpty ? 0 : Space.small)
        .motion(Motion.fade, value: threads)
        .togetherSheet($page)
        .task(id: app.social.revision) { threads = await app.social.replies(on: visit) }
    }

    private func row(_ thread: ReplyThread) -> some View {
        HStack(spacing: Space.row) {
            PersonMark(thread.person.displayName, picture: thread.person.avatarPath)
            VStack(alignment: .leading, spacing: 0) {
                Text(thread.person.firstName).fontWeight(thread.unreadCount > 0 ? .semibold : .regular)
                if let last = thread.lines.last { Text(last.isMine ? "You: \(last.text)" : last.text).type(.sub).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if thread.unreadCount > 0 { NewDot() }
        }
        .frame(minHeight: Row.height)
    }
}
