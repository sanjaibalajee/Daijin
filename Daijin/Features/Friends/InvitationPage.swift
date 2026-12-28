import DaijinCore
import SwiftUI

/// Somebody whose code or link was opened, and the one thing it was opened
/// for: adding them, or saying yes where they asked first.
struct InvitationPage: View {
    var person: SocialProfile
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// As it was when the page opened. Asking changes it, and the page is leaving then.
    @State private var hasAsked: Bool?
    @State private var isBusy = false
    @State private var taps = 0

    private var theyAsked: Bool { hasAsked ?? (app.social.tie(with: person.id) == .askedMe) }

    var body: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                // At the largest text the words need the room.
                if !typeSize.isAccessibilitySize { CatView(pose: .wave).frame(maxWidth: 220) }
                PersonMark(person.displayName, picture: person.avatarPath, side: 96).accessibilityHidden(true)
                VStack(spacing: Space.half) {
                    Text(theyAsked ? "\(person.displayName) wants to be friends" : person.displayName)
                        .type(.display)
                        .multilineTextAlignment(.center)
                        .shrinksToFit(.display, lines: 3)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("invitation-name")
                    Text("@\(person.handle)").type(.sub)
                }
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity)
        }
        .pageGround(Tint(for: person.displayName))
        .bottomAction(floats: true) {
            VStack(spacing: Space.small) {
                WideButton(theyAsked ? "Accept" : "Add \(person.firstName)", isBusy: isBusy) { add() }.accessibilityIdentifier("invitation-add")
                QuietButton("Not now") { close() }.disabled(isBusy).accessibilityIdentifier("invitation-later")
            }
        }
        // Felt at the tap: the answer may take a moment.
        .sensoryFeedback(Haptic.cat, trigger: taps)
        .onAppear { hasAsked = hasAsked ?? theyAsked }
        .presentsProblems()
    }

    private func add() {
        isBusy = true
        taps += 1
        Task {
            let isDone = theyAsked ? await app.social.accept(person.id) : await app.social.ask(person)
            isBusy = false
            // What went wrong is said here, and they can try again.
            if isDone { close() }
        }
    }

    /// Answered either way, the invitation has done its work.
    private func close() {
        app.social.forgetInvited()
        dismiss()
    }
}
