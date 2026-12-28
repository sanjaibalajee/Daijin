import DaijinCore
import SwiftUI

/// A face and one sentence that opens something: how plans, notes and wishes
/// show in a list and above the feed.
struct TogetherRow: View {
    var person: SocialProfile
    var words: String
    /// Said at the end, in gray.
    var state: String?
    var isNew = false
    /// It is over: the row steps back.
    var isOver = false
    var identifier: String
    var open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.row) {
                PersonMark(person.displayName, picture: person.avatarPath)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
                layout {
                    Text(words)
                        .foregroundStyle(isOver ? Color.secondaryInk : Color.primary)
                        .multilineTextAlignment(.leading)
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let state { Text(state).type(.sub).fixedSize() }
                }
                if isNew { NewDot() }
                Image(systemName: "chevron.right")
                    .font(TextRole.stamp.font)
                    .foregroundStyle(Color.secondaryInk)
                    .accessibilityHidden(true)
            }
            // Rows of several lines need air between them.
            .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
            .frame(minHeight: Row.target)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([words, state, isNew ? "New" : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}

extension AppModel {
    /// What a plan's row says.
    func words(for plan: PlanItem) -> String {
        let words = planWords, owner = plan.owner.firstName
        if plan.status == .cancelled { return "\(plan.isMine ? "You" : owner) called off \(words.occasion(plan.startsAt))" }
        if plan.needsAnswer, plan.wasMoved { return "\(owner) changed \(words.occasion(plan.startsAt))" }
        if plan.needsAnswer { return "\(owner) asks you to \(words.occasion(plan.startsAt))" }
        if let place = plan.place { return "\(words.title(plan.startsAt)) at \(social.facts(SharedSpot(place.spot)).name)" }
        let others = plan.people.map(\.profile).filter { $0.id != social.me?.session.userID }.map(\.firstName)
        return "\(words.title(plan.startsAt)) with \(PlanWords.list(others))"
    }

    /// The newest line on a plan that the user hasn't seen. Not of somebody they muted.
    func newLine(on plan: PlanItem) -> PlanItem.Line? {
        guard plan.status != .cancelled, let last = plan.lines.last(where: { line in !line.isMine && line.author.map { social.isMuted($0.id) } != true })
        else { return nil }
        let seen = social.keeper.linesSeen(on: plan.id, inSample: isDemo)
        return seen.map { $0 >= last.at } == true ? nil : last
    }

    /// "Kabir wrote", at the end of the plan's row until it was looked at.
    func news(on plan: PlanItem) -> String? { newLine(on: plan).map { "\($0.author?.firstName ?? "Somebody") wrote" } }

    /// Whose face stands for a plan: its maker's, or for the user's own the first they asked.
    func face(of plan: PlanItem) -> SocialProfile {
        plan.isMine ? plan.people.map(\.profile).first { $0.id != plan.owner.id } ?? plan.owner : plan.owner
    }

    /// "Asha left you a note at Thinnai"
    func words(for note: NoteItem) -> String {
        let place = social.facts(SharedSpot(note.spot)).name, name = note.person.firstName
        return note.isMine ? "For \(name) at \(place)" : "\(name) left you a note at \(place)"
    }
}

extension PlanStart {
    /// "You and Asha both want to go there", so that is the plan.
    init(_ want: SharedWant) { self.init(friends: want.friends.map(\.id), spots: [TogetherPlace(want.place)]) }
}

/// What stands above the feed: two quiet rows at most, so the first photo is on
/// the screen. What waits for an answer is always the first, and the second is
/// the way to the rest once there is more.
struct TogetherAbove: View {
    @Binding var path: [FriendsRoute]
    @Binding var page: TogetherRoute?
    @Environment(AppModel.self) private var app

    private static let most = 2

    /// Also asked by the feed, which keeps no gap where there is nothing, and
    /// which answers requests itself until there is a friend.
    static func lines(_ app: AppModel) -> TogetherLines {
        let social = app.social
        return TogetherLines(
            requests: social.friends.isEmpty ? [] : social.incoming, plans: social.plans, notes: social.notes, wants: social.sharedWants, read: social.keeper.read(inSample: app.isDemo)
        )
    }

    var body: some View {
        let lines = Self.lines(app)
        let hasAll = lines.hasMore || lines.shown.count > Self.most
        let shown = hasAll ? Array(lines.shown.prefix(Self.most - 1)) : lines.shown
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { row($0).fades() }
            if hasAll {
                let ids = Set(shown.map(\.id))
                let isNew = lines.shown.dropFirst(shown.count).contains(where: \.isWaiting)
                    || app.social.plans.contains { !ids.contains(TogetherLine.plan($0).id) && app.newLine(on: $0) != nil }
                Button { path.append(.together) } label: {
                    HStack(spacing: Space.row) {
                        Text("Plans and notes").frame(maxWidth: .infinity, alignment: .leading)
                        if isNew { NewDot() }
                        Image(systemName: "chevron.right").font(TextRole.stamp.font).accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.secondaryInk)
                    .frame(minHeight: Row.target)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(isNew ? "All plans and notes, New" : "All plans and notes")
                .accessibilityIdentifier("feed-together")
            }
        }
        .motion(Motion.move, value: shown.map(\.id))
        .task(id: app.social.revision) {
            for line in lines.shown { await app.social.lookUp(line.spot?.applePlaceID) }
        }
        #if DEBUG
        .task { if let asked = await TogetherDebug.page(app) { page = asked } }
        #endif
    }

    @ViewBuilder
    private func row(_ line: TogetherLine) -> some View {
        switch line {
        case .request(let first, let count):
            TogetherRow(
                person: first, words: count == 1 ? "\(first.displayName) wants to be friends" : "\(count) people want to be friends", identifier: "feed-requests"
            ) { path.append(.people) }
        case .plan(let plan):
            let news = app.news(on: plan)
            TogetherRow(person: app.face(of: plan), words: app.words(for: plan), state: news, isNew: plan.needsAnswer || news != nil, identifier: "feed-plan") {
                page = .plan(plan.id)
            }
        case .note(let note):
            TogetherRow(person: note.person, words: app.words(for: note), isNew: note.state == .opened, identifier: "feed-note") { page = .note(note.id) }
        case .want(let want):
            TogetherRow(person: want.friends[0], words: PlanWords.want(want.friends.map(\.firstName), place: want.place.name), identifier: "feed-want") {
                page = .newPlan(PlanStart(want))
            }
        }
    }
}

extension TogetherLines {
    /// No rows, and nothing behind them.
    static let none = TogetherLines(requests: [], plans: [], notes: NoteBox(), wants: [], read: [])
}

private extension TogetherLine {
    /// Somebody asked for an answer, or a note opened. Behind "Plans and notes" a dot says so.
    var isWaiting: Bool {
        switch self {
        case .request: true
        case .plan(let plan): plan.needsAnswer
        case .note(let note): note.state == .opened
        case .want: false
        }
    }

    /// Where it is about, when Apple has to be asked for the name.
    var spot: TogetherPlace? {
        switch self {
        case .request, .want: nil
        case .plan(let plan): plan.place?.spot
        case .note(let note): note.spot
        }
    }
}

/// Everything behind "All": plans, notes both ways, and where the user and a
/// friend both want to go.
struct TogetherView: View {
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?

    var body: some View {
        let social = app.social, notes = social.notes, read = social.keeper.read(inSample: app.isDemo)
        let wants = TogetherLines.open(social.sharedWants, plans: social.plans), received = notes.sealed + notes.opened
        let isEmpty = social.plans.isEmpty && received.isEmpty && notes.left.isEmpty && wants.isEmpty
        Page {
            if !social.plans.isEmpty {
                GroupHeading("Plans")
                ForEach(social.plans) { plan in
                    let news = app.news(on: plan)
                    TogetherRow(
                        person: app.face(of: plan), words: app.words(for: plan), state: news ?? (plan.isWaiting ? "Not sent yet" : nil), isNew: plan.needsAnswer || news != nil,
                        isOver: plan.isPast || plan.status == .cancelled || plan.myAnswer == .out, identifier: "plan-row"
                    ) { page = .plan(plan.id) }
                }
            }
            if !received.isEmpty {
                GroupHeading("Left for you")
                ForEach(received) { note in
                    let isNew = note.state == .opened && !read.contains(note.id)
                    TogetherRow(
                        person: note.person, words: app.words(for: note), state: note.state == .sealed ? "Sealed" : nil, isNew: isNew, identifier: "note-row"
                    ) { page = .note(note.id) }
                }
            }
            if !notes.left.isEmpty {
                GroupHeading("Left by you")
                ForEach(notes.left) { note in
                    TogetherRow(person: note.person, words: app.words(for: note), state: note.isWaiting ? "Not sent yet" : note.state == .thanked ? "Read" : "Left there", identifier: "note-left-row") {
                        page = .note(note.id)
                    }
                }
            }
            if !wants.isEmpty {
                GroupHeading("Both want to go")
                ForEach(wants) { want in
                    TogetherRow(person: want.friends[0], words: want.place.name, identifier: "want-row") { page = .newPlan(PlanStart(want)) }
                }
            }
        }
        .overlay {
            if isEmpty { CatNote("Nothing planned yet", .table, width: 220).accessibilityIdentifier("together-empty") }
        }
        .motion(Motion.move, value: social.plans.map(\.id))
        .motion(Motion.move, value: received.map(\.id) + notes.left.map(\.id))
        .navigationTitle("Plans and notes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !social.friends.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Make a plan", systemImage: "plus") { page = .newPlan(PlanStart()) }.accessibilityIdentifier("plan-new")
                }
            }
        }
        .refreshable { await social.refresh() }
        .togetherSheet($page)
        .task(id: social.revision) {
            for spot in social.plans.compactMap(\.place?.spot) + (received + notes.left).map(\.spot) { await social.lookUp(spot.applePlaceID) }
        }
    }
}
