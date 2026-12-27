import DaijinCore
import SwiftUI

/// Where the Friends tab goes from its first page.
enum FriendsRoute: Hashable {
    case people
    case person(SocialProfile)
    /// The user's own page, as friends see it.
    case own
    /// Looking through what friends shared.
    case search
    case account
    /// What friends did.
    case activity
    /// The user's own code, and reading a friend's.
    case invite
    /// Visits from before joining, to share a few.
    case earlier
    /// The user's own visits as friends see them.
    case shares
    case blocked
    /// Whom the user reported, to show them again.
    case hidden
    /// The user's own list of close friends.
    case close
    /// The list agreed to at sign-in, to read again.
    case agreement
    /// Plans, notes and shared wishes, all of them.
    case together
}

/// The fourth tab: what friends had, week by week. Signed out it is the cat and
/// one button.
struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var path: [FriendsRoute] = []
    /// A visit another part of the app, or a notice, asked for.
    @State private var opened: VisitRef?
    @State private var viewing: PhotoViewing?
    /// A plan, a note or a conversation over the feed.
    @State private var page: TogetherRoute?
    /// Somebody who became a friend just now, while their page is up.
    @State private var newFriend: SocialProfile?
    /// The user wants to make a plan with them, once that page is away.
    @State private var planned: SocialProfile.ID?
    @Namespace private var photos

    /// Whom to greet. It waits for the tab, and for whatever lies over it.
    private var greeting: SocialProfile? {
        app.tab == .friends && opened == nil && viewing == nil && page == nil && app.social.setup == nil ? app.social.newFriend : nil
    }

    /// What another part of the app wants shown here.
    private struct Asked: Equatable {
        var isReady: Bool
        var invited: String?
        var inviteTurn: Int
        var wantsAccount: Bool
        var ask: FriendsAsk?
        /// A code opened without a connection gets its turn once there is one.
        var isOffline: Bool
    }

    var body: some View {
        let social = app.social
        NavigationStack(path: $path) {
            ZStack { content }
                .motion(Motion.fade, value: social.phase)
                .pageGround()
                .navigationTitle("Friends")
                .navigationBarTitleDisplayMode(.inline)
                // The week is the heading.
                .toolbar(removing: .title)
                .marksSample(app.isDemo)
                .navigationDestination(for: FriendsRoute.self) { route in
                    switch route {
                    case .people: PeopleView()
                    case .person(let profile): PersonView(profile: profile)
                    case .own: OwnPersonView()
                    case .search: FriendSearchView()
                    case .account: FriendsAccountView()
                    case .activity: FriendActivityView()
                    case .invite: AddFriendPage()
                    case .earlier: EarlierVisitsPage()
                    case .shares: OwnSharesView()
                    case .blocked: BlockedView()
                    case .hidden: HiddenView()
                    case .close: CloseFriendsView()
                    case .agreement: AgreementPage()
                    case .together: TogetherView()
                    }
                }
        }
        .onChange(of: social.phase) { _, phase in if phase != .ready { path = [] } }
        .onChange(of: social.isLeaving) { _, isLeaving in if isLeaving { path = [] } }
        .watchesFriends(.calmly, isOn: app.tab == .friends)
        .visitSheet($opened)
        .togetherSheet($page)
        .photoViewer($viewing, in: photos)
        // A visit opened here can be deleted there.
        .visitUndoBar(isInFront: app.tab == .friends)
        // The feed shows it, so nothing may lie over the feed.
        .onChange(of: social.visitToShow, initial: true) { _, asked in if asked != nil { path = [] } }
        .fullScreenCover(isPresented: Binding { social.setup != nil } set: { _ in }) { SignInFlow() }
        .fullScreenCover(item: $newFriend, onDismiss: planWithNewFriend) { friend in
            NewFriendPage(friend: friend) {
                planned = friend.id
                newFriend = nil
            }
        }
        .onChange(of: greeting, initial: true) { _, friend in
            guard let friend else { return }
            newFriend = friend
            social.didWelcome()
        }
        .task(id: Asked(isReady: social.phase == .ready && social.setup == nil, invited: social.invited, inviteTurn: social.inviteTurn, wantsAccount: social.wantsAccount,
                        ask: social.asked, isOffline: social.invited != nil && social.isOffline)) {
            guard social.phase == .ready, social.setup == nil else { return }
            if social.wantsAccount {
                social.wantsAccount = false
                path = [.account]
            }
            if let ask = social.asked {
                social.asked = nil
                // Its own task: clearing the question ends this one.
                Task { await show(ask) }
            }
            if let person = await social.openInvited() { path = [.people, .person(person)] }
        }
        #if DEBUG
        .task(id: social.phase) {
            path = await FriendsDebug.path(app) ?? path
            page = await FriendsDebug.page(app) ?? page
        }
        #endif
    }

    private func planWithNewFriend() {
        guard let friend = planned else { return }
        planned = nil
        page = .newPlan(PlanStart(friends: [friend]))
    }

    private func show(_ ask: FriendsAsk) async {
        switch ask {
        case .person(let person):
            // Back from their photo, their page is already there.
            if case .person(let shown) = path.last, shown.id == person.id { return }
            path.append(.person(person))
        case .people: path = [.people]
        case .activity: path = [.activity]
        case .own(let id): opened = VisitRef(id: id)
        case .visit(let id):
            path = []
            guard let photo = await app.social.photo(of: id) else { return app.problem = "That visit is no longer there." }
            viewing = PhotoViewing(photos: [photo], first: photo.id)
        case .page(let page): self.page = page
        case .notice(let name): await show(app.social.resolve(notice: name))
        }
    }

    private var signedOutLine: String {
        if !app.social.isSample, let invited = app.social.invited { return "Sign in to add @\(invited)" }
        return app.social.wasSignedOut ? "You were signed out. Sign in to see your friends again." : "See where your friends eat"
    }

    private var signedOutCat: CatArt {
        let social = app.social
        return !social.isSample && social.invited != nil ? .wave : social.wasSignedOut ? .key : social.hasLeft ? .goodbye : .friendsTwo
    }

    @ViewBuilder
    private var content: some View {
        let social = app.social
        switch social.phase {
        case _ where social.isLeaving:
            CatPage(line: "Signing you out", pose: .goodbye) { ProgressView().frame(height: AppleButton.height) }
                .accessibilityIdentifier("signing-out")
        case .opening, .unavailable:
            // Without a server there is no tab to see this on.
            Color.ground.ignoresSafeArea()
        case .signedOut:
            CatPage(line: signedOutLine, pose: signedOutCat) {
                VStack(spacing: Space.small) {
                    if social.isSigningIn {
                        ProgressView().frame(height: AppleButton.height)
                    } else {
                        AppleButton { Task { await social.signIn() } }
                    }
                    OwnerLinks()
                }
            }
        case .unfinished:
            CatPage(line: "A few questions are left", pose: .ready) {
                UnfinishedActions()
            }
        case .unreachable:
            CatPage(line: "Daijin couldn’t reach the server", pose: .unplugged) {
                TryAgain()
            }
        case .ready where social.isSuspended:
            // Nobody sees them and nothing they do is taken, so the feed would only mislead.
            CatPage(line: "Your account is suspended", pose: .sulk) {
                SuspendedActions { path = [.account] }
            }
            .accessibilityIdentifier("suspended")
        case .ready:
            FeedView(path: $path, page: $page)
        }
    }
}

/// Asks the server once more.
private struct TryAgain: View {
    @Environment(AppModel.self) private var app
    @State private var isTrying = false

    var body: some View {
        WideButton("Try again", isBusy: isTrying) {
            isTrying = true
            Task {
                await app.social.refresh()
                isTrying = false
            }
        }
        .accessibilityIdentifier("friends-again")
    }
}

/// The pages of who publishes this build, to read before signing in. Only
/// those the owner of the build has set, and nothing when there are none.
private struct OwnerLinks: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    private var pages: OwnerPages {
        #if DEBUG
        FriendsDebug.pages ?? OwnerPages.ofThisBuild
        #else
        OwnerPages.ofThisBuild
        #endif
    }

    var body: some View {
        let pages = pages
        if !pages.isEmpty {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.large))
            layout {
                if let terms = pages.terms { link("Terms", terms, "sign-in-terms") }
                if let policy = pages.policy { link("Privacy policy", policy, "sign-in-policy") }
                if let support = pages.support { link("Write to us", support, "sign-in-support") }
            }
        }
    }

    private func link(_ title: String, _ page: URL, _ identifier: String) -> some View {
        Link(destination: page) {
            Text(title).type(.sub).lineLimit(1).fixedSize().frame(minWidth: Row.target, minHeight: Row.target).contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(identifier)
    }
}

/// Going on with a sign-in that stopped halfway, and the ways out of it.
private struct UnfinishedActions: View {
    @Environment(AppModel.self) private var app
    @State private var isDeleting = false
    @State private var isGoingOn = false

    var body: some View {
        VStack(spacing: Space.small) {
            WideButton("Continue", isBusy: isGoingOn || app.social.isDeletingAccount) {
                isGoingOn = true
                Task {
                    await app.social.continueSetup()
                    isGoingOn = false
                }
            }
            .accessibilityIdentifier("setup-continue")
            HStack {
                QuietButton("Sign out") { Task { await app.social.signOut() } }
                QuietButton("Delete account") { isDeleting = true }
                    .foregroundStyle(.red)
                    .confirmationDialog("Delete your account?", isPresented: $isDeleting, titleVisibility: .visible) {
                        Button("Delete account", role: .destructive) { Task { await app.social.deleteAccount() } }
                    } message: {
                        Text("Removes everything of yours on the server. Your journal and your money stay on this iPhone. Nobody can take your handle for 90 days, not even you. This can’t be undone.")
                    }
            }
            .disabled(app.social.isDeletingAccount)
        }
    }
}

/// Somebody to write to, where the owner of this build named an address, and
/// the account with its ways out.
private struct SuspendedActions: View {
    var openAccount: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: Space.small) {
            if let support = OwnerPages.ofThisBuild.support {
                WideButton("Write to us") { openURL(support) }.accessibilityIdentifier("suspended-support")
            }
            QuietButton("Account", action: openAccount).accessibilityIdentifier("suspended-account")
        }
    }
}

/// The cat, one line, and at most one thing to do.
struct CatPage<Action: View>: View {
    var line: String
    var pose = CatArt.sit
    @ViewBuilder var action: Action

    init(line: String, pose: CatArt = .sit, @ViewBuilder action: () -> Action) {
        self.line = line
        self.pose = pose
        self.action = action()
    }

    var body: some View {
        CenteredPage {
            VStack(spacing: Space.medium) {
                CatView(pose: pose).frame(maxWidth: 240)
                Text(line)
                    .foregroundStyle(Color.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.page)
        }
        .pageGround()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Always something: with nothing in it the whole page goes missing.
            VStack(spacing: 0) { action }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .padding(.bottom, Space.small)
                .frame(maxWidth: .infinity)
        }
    }
}

extension CatPage where Action == EmptyView {
    init(line: String, pose: CatArt = .sit) {
        self.init(line: line, pose: pose) { EmptyView() }
    }
}
