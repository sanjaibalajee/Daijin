import DaijinCore
import SwiftUI

/// One visit of a friend: who and when, the photo, then the place, and what they
/// had and where. The paw sits beside the lines, never on the photo. With three
/// things to do there, the time would leave a place's name half a line.
struct FriendVisitView: View {
    var item: FeedItem
    var photos: Namespace.ID
    /// It came since the user last looked.
    var isNew = false
    var openAuthor: () -> Void
    /// Opens the photo.
    var open: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var spotShown: SharedSpot?

    var body: some View {
        let spot = SharedSpot(item)
        let facts = app.social.facts(spot), time = app.friendlyTime(item.visit.visitedAt)
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.small) {
                Button(action: openAuthor) {
                    HStack(spacing: Space.row) {
                        PersonMark(item.author.displayName, picture: item.author.avatarPath, side: 36)
                        WhoAndWhen(name: item.author.displayName, time: time, isNew: isNew)
                    }
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                // The time is said with the visit.
                .accessibilityLabel(item.author.displayName)
                .accessibilityValue(isNew ? "New" : "")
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
                    // They saw it at the user's visit first, and wanted to go.
                    VisitLines(name: facts.name, detail: [item.visit.note, facts.area, app.social.isBecauseOfMe(item.id) ? "because of you" : nil])
                }
                .buttonStyle(PressableStyle())
                .accessibilityValue(time)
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

/// Whose photo comes next, and when it was.
struct WhoAndWhen: View {
    var name: String
    var time: String
    var isNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).fontWeight(.semibold)
            HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                if isNew { Text("New").font(TextRole.sub.font).fontWeight(.semibold).foregroundStyle(Color.persimmon).fades() }
                Text(isNew ? "· \(time)" : time).type(.sub).contentTransition(.opacity)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// The two lines under a photo. A time sits at the end of the first, or on a
/// line of its own where it doesn't fit there.
struct VisitLines: View {
    var name: String
    /// Left out where it stands above the photo.
    var time: String?
    /// What was had, and the area. There is no third thing.
    var detail: [String?]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NameThenTime {
                Text(name).fontWeight(.semibold)
                if let time { Text(time).type(.sub) }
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
            // Hidden, there is nothing left to mute.
            if isFriend, !app.social.isHidden(profile.id) {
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
