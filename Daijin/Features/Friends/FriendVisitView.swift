import DaijinCore
import SwiftUI

/// One visit of a friend: who, the photo, then place and time, then what they
/// had and where. The paw sits beside the lines, never on the photo.
struct FriendVisitView: View {
    var item: FeedItem
    var photos: Namespace.ID
    var openAuthor: () -> Void
    /// Opens the photo.
    var open: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var spotShown: SharedSpot?

    var body: some View {
        let spot = SharedSpot(item)
        let facts = app.social.facts(spot)
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.small) {
                Button(action: openAuthor) {
                    HStack(spacing: Space.row) {
                        PersonMark(item.author.displayName, picture: item.author.avatarPath)
                        Text(item.author.displayName).fontWeight(.semibold).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens their page")
                .accessibilityIdentifier("visit-author")
                PersonMenu(profile: item.author, visit: item.visit, spot: TogetherPlace(item))
            }
            if let moment = item.moment {
                Button(action: open) { MomentPhoto(moment: moment, place: facts.name) }
                    .buttonStyle(.plain)
                    .photoSource(item.photoID, in: photos)
                    .accessibilityHint("Opens the photo")
                    .accessibilityIdentifier("friend-photo")
            }
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.small))
            line {
                Button { if !app.showOnMap(spot) { spotShown = spot } } label: {
                    VisitLines(name: facts.name, time: app.friendlyTime(item.visit.visitedAt), detail: [item.visit.note, facts.area])
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("friend-visit")
                VisitActions(item: item, place: facts.name)
                // The drawing ends where the photo does, and stands beside the first line.
                .padding(typeSize.isAccessibilitySize ? .leading : .trailing, -9)
                .padding(.top, -3)
            }
        }
        .task(id: spot.appleID) { await app.social.lookUp(spot.appleID) }
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
    }
}

/// The two lines under a photo. Time sits at the end of the first, or on a line
/// of its own when the text is large.
struct VisitLines: View {
    var name: String
    var time: String
    /// What was had, and the area. There is no third thing.
    var detail: [String?]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
            line {
                Text(name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).type(.sub).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
            Facts(detail).type(.sub)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What can be done about someone, or about one of their visits: go there
/// together, mute, report and block, and on a friend's page also unfriend.
struct PersonMenu: View {
    var profile: SocialProfile
    /// Set beside a visit: the report is then about that visit.
    var visit: SharedVisit?
    /// Where that visit was, to go there together.
    var spot: TogetherPlace?
    var allowsRemoving = false
    @Environment(AppModel.self) private var app
    @State private var page: TogetherRoute?
    @State private var isReporting = false
    @State private var isBlocking = false
    @State private var isRemoving = false

    var body: some View {
        let isFriend = app.social.tie(with: profile.id) == .friend, isMuted = app.social.isMuted(profile.id)
        Menu {
            if isFriend, let spot {
                Button("Go there with \(profile.firstName)", systemImage: "calendar.badge.plus") {
                    page = .newPlan(PlanStart(friends: [profile.id], spots: [spot]))
                }
                .accessibilityIdentifier("visit-plan")
            }
            if isFriend {
                Button(isMuted ? "Unmute \(profile.firstName)" : "Mute \(profile.firstName)", systemImage: isMuted ? "speaker.wave.2" : "speaker.slash") {
                    Task { await app.social.setMuted(!isMuted, profile.id) }
                }
                .accessibilityHint(isMuted ? "" : "Their visits stay on their page only. They aren’t told.")
                .accessibilityIdentifier("mute")
            }
            Button(visit == nil ? "Report \(profile.firstName)" : "Report this visit", systemImage: "flag") { isReporting = true }
                .accessibilityIdentifier("report")
            if allowsRemoving, isFriend {
                Button("Remove friend", systemImage: "person.badge.minus") { isRemoving = true }
                    .accessibilityIdentifier("remove-friend")
            }
            Button("Block \(profile.firstName)", systemImage: "hand.raised", role: .destructive) { isBlocking = true }
                .accessibilityIdentifier("block")
        } label: {
            if visit == nil {
                Image(systemName: "ellipsis")
            } else {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondaryInk)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                    .contentShape(.rect)
            }
        }
        .accessibilityLabel("More about \(profile.firstName)")
        .accessibilityIdentifier("person-menu")
        .togetherSheet($page)
        .sheet(isPresented: $isReporting) { ReportSheet(profile: profile, visit: visit) }
        .confirmationDialog("Block \(profile.displayName)?", isPresented: $isBlocking, titleVisibility: .visible) {
            Button("Block", role: .destructive) { Task { await app.social.block(profile.id) } }
        } message: {
            Text("You’re no longer friends, and neither of you sees the other. \(profile.firstName) isn’t told.")
        }
        .confirmationDialog("Remove \(profile.displayName)?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) { Task { await app.social.remove(profile.id) } }
        } message: {
            Text("You stop seeing each other’s visits. \(profile.firstName) isn’t told.")
        }
    }
}
