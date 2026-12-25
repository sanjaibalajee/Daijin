import DaijinCore
import SwiftUI

/// Where the Friends tab goes from its first page.
enum FriendsRoute: Hashable {
    case people
    case person(SocialProfile)
    case account
    /// The user's own visits as friends see them.
    case shares
    case blocked
    /// The list agreed to at sign-in, to read again.
    case agreement
    #if DEBUG
    case lines
    #endif
}

/// The fourth tab: what friends had, week by week. Signed out it is the cat and
/// one button.
struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var path: [FriendsRoute] = []

    var body: some View {
        let social = app.social
        NavigationStack(path: $path) {
            content
                .background(Color.ground)
                .navigationTitle("Friends")
                .navigationBarTitleDisplayMode(.inline)
                // The week is the heading.
                .toolbar(removing: .title)
                .marksSample(app.isDemo)
                .navigationDestination(for: FriendsRoute.self) { route in
                    switch route {
                    case .people: PeopleView()
                    case .person(let profile): PersonView(profile: profile)
                    case .account: FriendsAccountView()
                    case .shares: OwnSharesView()
                    case .blocked: BlockedView()
                    case .agreement: AgreementPage()
                    #if DEBUG
                    case .lines: FriendsLinesPage()
                    #endif
                    }
                }
        }
        .onChange(of: social.phase) { _, phase in if phase != .ready { path = [] } }
        .fullScreenCover(isPresented: Binding { social.setup != nil } set: { _ in }) { SignInFlow() }
        #if DEBUG
        .task(id: social.phase) { path = await FriendsDebug.path(app) ?? path }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        let social = app.social
        switch social.phase {
        case .opening:
            Color.ground.ignoresSafeArea()
        case .unavailable:
            CatPage(line: "Friends isn’t set up in this build of Daijin", pose: .sleep)
        case .signedOut:
            CatPage(line: "See where your friends eat") {
                if social.isSigningIn {
                    ProgressView().frame(height: AppleButton.height)
                } else {
                    AppleButton { Task { await social.signIn() } }
                }
            }
        case .unfinished:
            CatPage(line: "A few questions are left") {
                WideButton("Continue") { Task { await social.continueSetup() } }
                    .accessibilityIdentifier("setup-continue")
            }
        case .unreachable:
            CatPage(line: "Daijin couldn’t reach the server", pose: .sleep) {
                WideButton("Try again") { Task { await social.refresh() } }
            }
        case .ready:
            FeedView(path: $path)
        }
    }
}

/// The cat, one line, and at most one thing to do.
struct CatPage<Action: View>: View {
    var line: String
    var pose = CatView.Pose.sit
    @ViewBuilder var action: Action

    init(line: String, pose: CatView.Pose = .sit, @ViewBuilder action: () -> Action) {
        self.line = line
        self.pose = pose
        self.action = action()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.medium) {
                CatView(pose: pose).frame(width: 148)
                Text(line)
                    .foregroundStyle(Color.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.9 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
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
    init(line: String, pose: CatView.Pose = .sit) {
        self.init(line: line, pose: pose) { EmptyView() }
    }
}
