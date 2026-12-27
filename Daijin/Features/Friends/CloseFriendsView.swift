import DaijinCore
import SwiftUI

/// The user's friends, with a check beside the close ones. Nobody on it learns
/// that there is a list, so this page is the only place that shows it.
struct CloseFriendsView: View {
    @Environment(AppModel.self) private var app
    /// Coming off the list, this friend loses what they see now.
    @State private var leaving: SocialProfile?
    /// Under way, so a second tap doesn't undo the first.
    @State private var working: Set<SocialProfile.ID> = []

    var body: some View {
        let social = app.social
        Page {
            ForEach(social.friends) { friend in
                let isClose = social.isClose(friend.id)
                Button { Task { await change(friend, to: !isClose) } } label: {
                    CloseRow(profile: friend, isClose: isClose)
                }
                .buttonStyle(PressableStyle())
                .disabled(working.contains(friend.id))
                .accessibilityAddTraits(isClose ? .isSelected : [])
                .accessibilityIdentifier("close-friend")
            }
        }
        .overlay {
            if social.friends.isEmpty { CatNote("No friends here yet", CatMotion.Clip.lookAround).accessibilityIdentifier("close-empty") }
        }
        .sensoryFeedback(Haptic.selection, trigger: social.closeFriends)
        .navigationTitle("Close friends")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Take \(leaving?.firstName ?? "") off the list?",
            isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible, presenting: leaving
        ) { friend in
            Button("Take off", role: .destructive) { Task { await set(friend, to: false) } }
        } message: { friend in
            Text("\(friend.firstName) no longer sees what you share with close friends, and their paws and replies there go. They aren’t told.")
        }
    }

    /// Taking somebody off is asked about only while there is something to lose.
    private func change(_ friend: SocialProfile, to isClose: Bool) async {
        if !isClose, await app.social.sharesWithCloseFriends() {
            leaving = friend
        } else {
            await set(friend, to: isClose)
        }
    }

    private func set(_ friend: SocialProfile, to isClose: Bool) async {
        guard working.insert(friend.id).inserted else { return }
        await app.social.setClose(isClose, friend.id)
        working.remove(friend.id)
    }
}

private struct CloseRow: View {
    var profile: SocialProfile
    var isClose: Bool

    var body: some View {
        HStack(spacing: Space.row) {
            PersonMark(profile.displayName, picture: profile.avatarPath, side: 40).accessibilityHidden(true)
            Text(profile.displayName).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: isClose ? "checkmark.circle.fill" : "circle")
                .font(TextRole.title.font)
                .foregroundStyle(isClose ? .primary : Color.secondaryInk)
                .swapsSymbol(isClose)
                .accessibilityHidden(true)
        }
        .frame(minHeight: Row.height)
        .contentShape(.rect)
    }
}
