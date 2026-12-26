import DaijinCore
import SwiftUI

/// Who asks, who is a friend, who was asked, and finding someone by handle.
struct PeopleView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var found: [SocialProfile] = []
    /// What `found` answers, so an old answer never shows under new letters.
    @State private var answered = ""
    @State private var isUnreachable = false

    var body: some View {
        let social = app.social
        Page {
            if query.isEmpty { lists } else { results }
        }
        .overlay { if query.isEmpty ? isAlone : hasNoResult { empty } }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find by handle")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .refreshable { await social.refresh() }
        .task(id: query) { await search() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { InviteLink() }
        }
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
        ForEach(social.incoming) { RequestRow(profile: $0.profile) }
        if !social.friends.isEmpty {
            GroupHeading("Friends")
            ForEach(social.friends) { PersonRow(profile: $0) }
        }
        if !social.outgoing.isEmpty {
            GroupHeading("Asked")
            ForEach(social.outgoing) { request in
                PersonRow(profile: request.profile, action: "Cancel") { await social.remove(request.id) }
            }
        }
    }

    // MARK: - Search

    private var hasNoResult: Bool { query.count >= 2 && answered == query && found.isEmpty }

    @ViewBuilder
    private var results: some View {
        let social = app.social
        ForEach(answered.isEmpty ? [] : found) { profile in
            switch social.tie(with: profile.id) {
            case .stranger: PersonRow(profile: profile, action: "Add") { await social.ask(profile.id) }
            case .askedMe: PersonRow(profile: profile, action: "Accept") { await social.accept(profile.id) }
            case .askedByMe: PersonRow(profile: profile, note: "Asked")
            case .friend: PersonRow(profile: profile)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: Space.medium) {
            if query.isEmpty { CatView().frame(width: 132) }
            Text(query.isEmpty ? "No friends here yet" : isUnreachable ? "Daijin couldn’t reach the server" : "Nobody with that handle")
                .foregroundStyle(Color.secondaryInk)
        }
        .accessibilityIdentifier("people-empty")
    }

    private func search() async {
        guard query.count >= 2 else {
            found = []
            answered = ""
            return
        }
        // Waits for a pause in the typing: each search counts against the day.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let asked = query
        do {
            found = try await app.social.find(asked)
            isUnreachable = false
        } catch {
            found = []
            isUnreachable = true
        }
        if !Task.isCancelled { answered = asked }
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
                    PersonMark(profile.displayName, side: 40)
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
                    Task {
                        await act()
                        isBusy = false
                    }
                } label: {
                    Text(action).font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
                }
                .buttonStyle(.quietCapsule)
                .disabled(isBusy)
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

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.small))
        layout {
            Button { answer { await app.social.accept(profile.id) } } label: { label("Accept") }
                .prominentAction()
                .accessibilityLabel("Accept \(profile.displayName)")
                .accessibilityIdentifier("request-accept")
            Button { answer { await app.social.remove(profile.id) } } label: { label("Decline") }
                .buttonStyle(.quietCapsule)
                .accessibilityLabel("Decline \(profile.displayName)")
                .accessibilityIdentifier("request-decline")
        }
        .buttonBorderShape(.capsule)
        .disabled(isBusy)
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

/// Hands a plain line with the user's handle to the system's share sheet.
struct InviteLink: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ShareLink(item: Self.words(handle: app.social.handle)) { Label("Invite", systemImage: "square.and.arrow.up") }
            .accessibilityIdentifier("invite")
    }

    static func words(handle: String) -> String {
        "I’m @\(handle) on Daijin. Add me and we’ll see where each other eats."
    }
}

/// People the user blocked. Unblocking doesn't make anyone friends again.
struct BlockedView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let social = app.social
        Page {
            let isLarge = typeSize.isAccessibilitySize
            let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
            let line = isLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
            ForEach(social.blocked) { person in
                row {
                    HStack(spacing: Space.row) {
                        PersonMark(person.displayName, side: 40)
                        line {
                            Text(person.displayName).lineLimit(isLarge ? 2 : 1).layoutPriority(1)
                            Text("@\(person.handle)").type(.sub).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("blocked-person")
                    Button { Task { await social.unblock(person.id) } } label: {
                        Text("Unblock").font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
                    }
                    .buttonStyle(.quietCapsule)
                    .accessibilityLabel("Unblock \(person.displayName)")
                    .accessibilityIdentifier("unblock")
                }
                .padding(.vertical, isLarge ? Space.row : 0)
                .frame(minHeight: Row.height)
            }
        }
        .overlay {
            if social.blocked.isEmpty {
                Text("Nobody is blocked")
                    .foregroundStyle(Color.secondaryInk)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("blocked-empty")
            }
        }
        .navigationTitle("Blocked")
        .navigationBarTitleDisplayMode(.inline)
        .task { await social.refreshBlocked() }
    }
}
