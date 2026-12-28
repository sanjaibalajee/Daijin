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
                LineBubble(
                    line: WrittenLine(
                        id: line.id.rawValue, author: thread.person, text: line.text, isMine: line.isMine, isWaiting: line.isWaiting, isNotSent: line.isNotSent
                    ),
                    identifier: "reply"
                ) {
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
        LineField(
            prompt: other.map { "Write to \($0.firstName)" } ?? "Write", text: $text, limit: VisitReply.textLimit, identifier: "reply", isWriting: $isWriting, send: send
        )
    }

    private func send(_ words: String) {
        sent += 1
        Task {
            var delivery: SocialModel.Delivery?
            if let thread { delivery = await app.social.reply(words, in: thread) } else if let item { delivery = await app.social.reply(words, to: item) }
            if delivery?.keepsWords != true { text.takeBack(words) }
        }
    }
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
