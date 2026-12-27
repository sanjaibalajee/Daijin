import DaijinCore
import SwiftUI

/// Who asks, who is a friend, who was asked, and finding someone by handle.
/// Whoever shared last stands first, and those who haven’t yet by themselves.
struct PeopleView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var found: [SocialProfile] = []
    /// What `found` answers, so an old answer never shows under new letters.
    @State private var answered = ""
    /// Why there is no answer, if there is none.
    @State private var failure: SocialError?
    /// Friends in the order they shared. Until it is read they stand by name.
    @State private var roll: FriendRoll?

    var body: some View {
        let social = app.social
        Page {
            if query.isEmpty { lists } else { results }
        }
        .overlay { if query.isEmpty ? isAlone : isTooShort || hasNoResult { empty } }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find by handle")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .refreshable { await social.refresh() }
        .task(id: query) { await search() }
        .task(id: social.revision) { roll = await social.roll() ?? roll }
        // Not under the letters being typed: the field is one way, this is the other.
        .bottomAction {
            VStack(spacing: 0) {
                if query.isEmpty {
                    NavigationLink(value: FriendsRoute.invite) { WideLabel("Add a friend") }
                        .prominentAction()
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("invite")
                }
            }
        }
        .watchesFriends(isOn: !social.outgoing.isEmpty)
        // An answered request goes down to the friends, and one just sent to the asked.
        .motion(Motion.move, value: [social.incoming.map(\.id), social.friends.map(\.id), social.outgoing.map(\.id)])
        #if DEBUG
        .onAppear { if text.isEmpty { text = FriendsDebug.query } }
        #endif
    }

    private var query: String {
        text.trimmingCharacters(in: .whitespaces).lowercased().replacing("@", with: "")
    }

    // MARK: - Everyone

    private var isAlone: Bool {
        let social = app.social
        return social.incoming.isEmpty && social.outgoing.isEmpty && social.friends.isEmpty
    }

    @ViewBuilder
    private var lists: some View {
        let social = app.social
        NoticesQuestion()
        ForEach(social.incoming) { RequestRow(profile: $0.profile) }
        if !social.friends.isEmpty {
            // What was eaten is looked for on this iPhone. The field above asks the server, and only for handles.
            NavigationLink(value: FriendsRoute.search) { ActionRow(symbol: "magnifyingglass", title: "Search what friends shared") }
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityIdentifier("friends-search")
            // A new friend is in the list before their order is read again.
            let known = roll.map { FriendRoll($0, of: social.friends) } ?? FriendRoll(friends: social.friends, last: [:])
            if roll == nil || !known.sharing.isEmpty { GroupHeading("Friends") }
            ForEach(known.sharing) { PersonRow(profile: $0.profile, note: kept(from: $0.id) ?? app.friendlyDay($0.lastAt)) }
            if roll != nil, !known.quiet.isEmpty { GroupHeading("Nothing shared yet") }
            ForEach(known.quiet) { PersonRow(profile: $0, note: kept(from: $0.id)) }
        }
        if !social.outgoing.isEmpty {
            GroupHeading("Asked")
            ForEach(social.outgoing) { request in
                PersonRow(profile: request.profile, action: "Cancel") { await social.remove(request.id) }
            }
        }
    }

    /// Why nothing of a friend is in the feed.
    private func kept(from id: SocialProfile.ID) -> String? {
        app.social.isHidden(id) ? "Hidden" : app.social.isMuted(id) ? "Muted" : nil
    }

    // MARK: - Search

    /// The server answers to no fewer.
    private static let fewestLetters = 3

    private var isTooShort: Bool { !query.isEmpty && query.count < Self.fewestLetters }
    private var hasNoResult: Bool { query.count >= Self.fewestLetters && answered == query && found.allSatisfy { app.social.isHidden($0.id) } }

    @ViewBuilder
    private var results: some View {
        let social = app.social
        NoticesQuestion()
        ForEach(answered.isEmpty ? [] : found.filter { !social.isHidden($0.id) }) { profile in
            switch social.tie(with: profile.id) {
            case .stranger: PersonRow(profile: profile, action: "Add") { await social.ask(profile) }
            case .askedMe: PersonRow(profile: profile, action: "Accept") { await social.accept(profile.id) }
            case .askedByMe: PersonRow(profile: profile, note: "Asked")
            case .friend: PersonRow(profile: profile)
            }
        }
    }

    private var empty: some View {
        Group {
            if query.isEmpty {
                CatNote("No friends here yet", CatMotion.Clip.search)
            } else if isTooShort {
                CatNote("Type at least \(Self.fewestLetters) letters", .magnifier, width: 120)
            } else if failure == .tooMany {
                CatNote("That’s a lot of searches for one day. Try again tomorrow, or scan their code.", .napping, width: 120)
            } else if failure != nil {
                CatNote("Daijin couldn’t reach the server", .unplugged, width: 120)
            } else {
                CatNote("Nobody with that handle", .confused, width: 120)
            }
        }
        .accessibilityIdentifier("people-empty")
    }

    private func search() async {
        guard query.count >= Self.fewestLetters else {
            found = []
            answered = ""
            return
        }
        // Waits for a pause in the typing: each search counts against the day.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let asked = query
        do {
            let people = try await app.social.find(asked)
            guard !Task.isCancelled else { return }
            found = people
            failure = nil
        } catch {
            // Another letter was typed, and that search has its own answer.
            guard !Task.isCancelled else { return }
            found = []
            failure = error as? SocialError ?? .offline
        }
        answered = asked
    }
}

private extension FriendRoll {
    /// The order as it was read, for the friends there are now.
    init(_ roll: FriendRoll, of friends: [SocialProfile]) {
        self.init(friends: friends, last: Dictionary(roll.sharing.map { ($0.id, $0.lastAt) }, uniquingKeysWith: { first, _ in first }))
    }
}

extension AppModel {
    /// "Today", "Tuesday", "13 Dec": when somebody last shared.
    func friendlyDay(_ date: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return date.formatted(.dateTime.weekday(.wide))
        default:
            let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
            return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())
        }
    }
}

/// The heading of a group of rows, with its own room above.
struct GroupHeading: View {
    var title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .padding(.top, Space.extraLarge)
            .padding(.bottom, Space.half)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Someone on one line: name, handle, and at most one thing to do.
struct PersonRow: View {
    var profile: SocialProfile
    /// Said at the end of the row when there is nothing to do.
    var note: String?
    var action: String?
    var act: (() async -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isBusy = false
    @State private var taps = 0

    init(profile: SocialProfile, note: String? = nil) {
        self.profile = profile
        self.note = note
    }

    init(profile: SocialProfile, action: String, act: @escaping () async -> Void) {
        self.profile = profile
        self.action = action
        self.act = act
    }

    var body: some View {
        // Beside large words a button would leave no room for the handle.
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.row))
        row {
            // The list would add an arrow to every row.
            NavigationLink(value: FriendsRoute.person(profile)) {
                HStack(spacing: Space.row) {
                    PersonMark(profile.displayName, picture: profile.avatarPath, side: 40)
                    let line = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
                    line {
                        Text(profile.displayName).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).layoutPriority(1)
                        Text("@\(profile.handle)").type(.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("person")
            if let note { Text(note).type(.sub) }
            if let action, let act {
                Button {
                    isBusy = true
                    taps += 1
                    Task {
                        await act()
                        isBusy = false
                    }
                } label: {
                    Text(action).font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
                }
                .buttonStyle(.quietCapsule)
                .disabled(isBusy)
                // Felt at the tap: the answer may take a moment.
                .sensoryFeedback(action == "Cancel" ? Haptic.selection : Haptic.cat, trigger: taps)
                .accessibilityLabel("\(action) \(profile.displayName)")
                .accessibilityIdentifier("person-action")
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : Space.half)
        .frame(minHeight: Row.height)
    }
}

/// Someone who asked, and the two answers.
struct RequestRow: View {
    var profile: SocialProfile
    @Environment(AppModel.self) private var app
    @State private var isBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            PersonRow(profile: profile)
            RequestAnswers(profile: profile)
        }
        .padding(.bottom, Space.small)
    }
}

/// "Accept" and "Decline", side by side, or stacked when the words are large.
struct RequestAnswers: View {
    var profile: SocialProfile
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isBusy = false
    @State private var accepted = 0
    @State private var declined = 0

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.small))
        layout {
            Button { accepted += 1; answer { await app.social.accept(profile.id) } } label: { label("Accept") }
                .prominentAction()
                .accessibilityLabel("Accept \(profile.displayName)")
                .accessibilityIdentifier("request-accept")
            Button { declined += 1; answer { await app.social.remove(profile.id) } } label: { label("Decline") }
                .buttonStyle(.quietCapsule)
                .accessibilityLabel("Decline \(profile.displayName)")
                .accessibilityIdentifier("request-decline")
        }
        .buttonBorderShape(.capsule)
        .disabled(isBusy)
        .sensoryFeedback(Haptic.cat, trigger: accepted)
        .sensoryFeedback(Haptic.selection, trigger: declined)
    }

    private func label(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: Row.target - 14)
    }

    private func answer(_ work: @escaping () async -> Bool) {
        isBusy = true
        Task {
            _ = await work()
            isBusy = false
        }
    }
}

/// People the user blocked. Unblocking doesn't make anyone friends again.
struct BlockedView: View {
    @Environment(AppModel.self) private var app
    @State private var reported: SocialProfile?

    var body: some View {
        let social = app.social
        Page {
            ForEach(social.blocked) { person in
                LeftOutRow(name: person.displayName, handle: person.handle, action: "Unblock", identifiers: ("blocked-person", "unblock")) {
                    _ = await social.unblock(person.id)
                } report: {
                    reported = SocialProfile(id: person.id, handle: person.handle, displayName: person.displayName)
                }
            }
        }
        .overlay { if social.blocked.isEmpty { CatNote("Nobody is blocked", .napping).accessibilityIdentifier("blocked-empty") } }
        .navigationTitle("Blocked")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $reported) { ReportSheet(profile: $0) }
        .task { await social.refreshBlocked() }
    }
}

/// People the user reported. Shown again, a friend is as before.
struct HiddenView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let social = app.social
        Page {
            ForEach(social.hidden) { person in
                LeftOutRow(name: person.displayName, handle: person.handle, action: "Show", identifiers: ("hidden-person", "unhide")) {
                    await social.unhide(person.id)
                }
            }
        }
        .overlay { if social.hidden.isEmpty { CatNote("Nobody is hidden", .napping).accessibilityIdentifier("hidden-empty") } }
        .navigationTitle("Hidden")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Somebody kept off the user's screens, and the way back.
private struct LeftOutRow: View {
    var name: String
    var handle: String
    var action: String
    var identifiers: (person: String, action: String)
    var act: () async -> Void
    /// Offered beside the way back, for somebody blocked before they were reported.
    var report: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
        let line = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        row {
            HStack(spacing: Space.row) {
                PersonMark(name, side: 40)
                line {
                    Text(name).lineLimit(isLarge ? 2 : 1).layoutPriority(1)
                    Text("@\(handle)").type(.sub).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifiers.person)
            Button { Task { await act() } } label: {
                Text(action).font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
            }
            .buttonStyle(.quietCapsule)
            .accessibilityLabel("\(action) \(name)")
            .accessibilityIdentifier(identifiers.action)
            if let report {
                Menu {
                    Button("Report \(name)", systemImage: "flag", action: report).accessibilityIdentifier("blocked-report")
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color.secondaryInk).frame(minWidth: Row.target, minHeight: Row.target).contentShape(.rect)
                }
                .accessibilityLabel("More about \(name)")
                .accessibilityIdentifier("blocked-more")
            }
        }
        .padding(.vertical, isLarge ? Space.row : 0)
        .frame(minHeight: Row.height)
    }
}
