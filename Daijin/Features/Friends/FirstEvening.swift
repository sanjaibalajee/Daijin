import DaijinCore
import SwiftUI

/// Somebody became a friend: the two faces come together, and there is
/// something to do with them right away.
struct NewFriendPage: View {
    var friend: SocialProfile
    /// Closes the page and makes a plan with them.
    var plan: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isTogether = false

    private static let side: CGFloat = 96

    var body: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                // At the largest text the words need the room.
                if !typeSize.isAccessibilitySize { CatView(pose: .friendsTwo).frame(maxWidth: 260) }
                ZStack {
                    face(app.social.displayName, app.social.picture).offset(x: isTogether ? -Self.side * 0.4 : -140)
                    face(friend.displayName, friend.avatarPath).offset(x: isTogether ? Self.side * 0.4 : 140)
                }
                .opacity(isTogether ? 1 : 0)
                .accessibilityHidden(true)
                Text("You and \(friend.firstName) are friends")
                    .type(.display)
                    .multilineTextAlignment(.center)
                    .shrinksToFit(.display, lines: 3)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("new-friend")
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity)
        }
        .pageGround(Tint(for: friend.displayName))
        .bottomAction(floats: true) {
            VStack(spacing: Space.small) {
                WideButton("Plan a meal with \(friend.firstName)", action: plan).accessibilityIdentifier("new-friend-plan")
                QuietButton("Not now") { dismiss() }.accessibilityIdentifier("new-friend-done")
            }
        }
        .sensoryFeedback(Haptic.saved, trigger: isTogether)
        .task {
            // Once the page itself has come up.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(Motion.gentle(Motion.arrive, reduceMotion: reduceMotion)) { isTogether = true }
        }
    }

    private func face(_ name: String, _ picture: String?) -> some View {
        PersonMark(name, picture: picture, side: Self.side).padding(Space.half).background(Color.ground, in: .circle)
    }
}

/// The feed before a friend has shared anything: they are here, and three
/// things to begin with.
struct FirstEvening: View {
    var friends: [SocialProfile]
    @Binding var path: [FriendsRoute]
    @Binding var page: TogetherRoute?
    @Environment(AppModel.self) private var app
    /// Visits from before joining that could go to friends.
    @State private var earlierCount = 0
    @State private var picksSpot = false
    /// Where a note is to be left, once the search for the place is away.
    @State private var noteSpot: TogetherPlace?

    /// With one friend there is no question who is meant.
    private var only: SocialProfile? { friends.count == 1 ? friends.first : nil }

    private var title: String {
        if let only { return "\(only.firstName) is here" }
        return friends.count > 3 ? "Your friends are here" : "\(friends.map(\.firstName).formatted(.list(type: .and))) are here"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            VStack(spacing: Space.medium) {
                CatView(pose: friends.count > 1 ? .friendsMany : .friendsTwo).frame(maxWidth: 240)
                Text(title).type(.display).multilineTextAlignment(.center).shrinksToFit(.display, lines: 2).accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                row("calendar.badge.plus", .leaf, only.map { "Plan a meal with \($0.firstName)" } ?? "Plan a meal", "first-plan") {
                    page = .newPlan(PlanStart(friends: only.map { [$0.id] } ?? []))
                }
                row("envelope", .rose, only.map { "Leave \($0.firstName) a note at a place" } ?? "Leave a note at a place", "first-note") { picksSpot = true }
                if earlierCount > 0 {
                    row("photo.on.rectangle", .sea, earlierCount == 1 ? "Share your 1 earlier visit" : "Share some of your \(earlierCount) earlier visits", "first-earlier") {
                        path.append(.earlier)
                    }
                    .fades()
                }
            }
        }
        .motion(Motion.move, value: earlierCount)
        .task(id: Key(journal: app.journalRevision, friends: app.social.revision)) { earlierCount = await app.social.earlierVisits().count }
        .sheet(isPresented: $picksSpot) {
            if let noteSpot { page = .newNote(noteSpot, for: only?.id) }
            noteSpot = nil
        } content: {
            PlacePicker(title: "Where", purpose: .look) { noteSpot = TogetherPlace($0) }
        }
    }

    private struct Key: Equatable {
        var journal: Int
        var friends: Int
    }

    private func row(_ symbol: String, _ tint: Tint, _ title: String, _ identifier: String, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: Space.medium) {
                IconSlot(symbol, tint: tint)
                Text(title).fontWeight(.semibold).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
            }
            .frame(minHeight: Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(identifier)
    }
}

/// The user's visits from before joining, to look through and share a few.
/// Nothing is picked for them.
struct EarlierVisitsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// `nil` until the journal has answered.
    @State private var visits: [SocialModel.EarlierVisit]?
    @State private var picked: Set<Visit.ID> = []
    @State private var isSharing = false
    @State private var isDone = false
    /// Friends see all of the shared ones without the two hours.
    @State private var areSeenAtOnce = false

    private var sharedLine: String {
        if app.social.isOffline { return "Friends see them once you’re online" }
        return areSeenAtOnce ? "Friends see them now" : "Friends see them within two hours"
    }

    var body: some View {
        ZStack {
            if isDone {
                CatPage(line: sharedLine, pose: .proud) {
                    WideButton("Done") { dismiss() }.accessibilityIdentifier("earlier-done")
                }
                .fades()
            } else if let visits {
                if visits.isEmpty {
                    CatNote("No earlier visits left to share", .camera)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("earlier-empty")
                } else {
                    grid(visits).fades()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .motion(Motion.move, value: isDone)
        .pageGround()
        .navigationTitle("Earlier visits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let visits, !visits.isEmpty, !isDone {
                ToolbarItem(placement: .topBarTrailing) {
                    let isAll = picked.count == visits.count
                    Button(isAll ? "None" : "All") { picked = isAll ? [] : Set(visits.map(\.id)) }.accessibilityIdentifier("earlier-all")
                }
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: picked)
        .sensoryFeedback(Haptic.saved, trigger: isDone)
        .task(id: app.journalRevision) {
            guard !isDone, !isSharing else { return }
            let found = await app.social.earlierVisits()
            guard !Task.isCancelled else { return }
            picked.formIntersection(found.map(\.id))
            visits = found
        }
    }

    private func grid(_ visits: [SocialModel.EarlierVisit]) -> some View {
        ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: Space.row, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 3),
                spacing: Space.medium
            ) {
                ForEach(visits) { cell($0) }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.medium)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .bottomAction {
            WideButton(picked.isEmpty ? "Pick what friends may see" : picked.count == 1 ? "Share 1 visit" : "Share \(picked.count) visits", isBusy: isSharing) { share(visits) }
                .disabled(picked.isEmpty)
                .rollsDigits(picked.count)
                .accessibilityIdentifier("earlier-share")
        }
    }

    private func cell(_ one: SocialModel.EarlierVisit) -> some View {
        let isOn = picked.contains(one.id), day = app.friendlyDay(one.visit.shownStart)
        return Button { toggle(one.id) } label: {
            VStack(alignment: .leading, spacing: Space.half) {
                PlaceFace(moment: one.visit.moment, facts: app.social.facts(SharedSpot(one.place)))
                    .opacity(isOn || picked.isEmpty ? 1 : 0.6)
                    .overlay {
                        if isOn { RoundedRectangle(cornerRadius: Radius.thumbnail + 3, style: .continuous).stroke(Color.persimmon, lineWidth: 3).padding(-3) }
                    }
                HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Color.persimmon : Color.secondaryInk).swapsSymbol(isOn)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(one.place.name).foregroundStyle(.primary).lineLimit(2)
                        Text(day).foregroundStyle(Color.secondaryInk)
                    }
                }
                .font(TextRole.sub.font)
                .multilineTextAlignment(.leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .motion(Motion.quick, value: isOn)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([one.place.name, one.visit.note, day].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("earlier-visit")
    }

    private func toggle(_ id: Visit.ID) {
        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
    }

    private func share(_ visits: [SocialModel.EarlierVisit]) {
        isSharing = true
        let shared = visits.filter { picked.contains($0.id) }
        areSeenAtOnce = shared.allSatisfy { app.social.isSeenAtOnce($0.visit.startedAt) }
        Task {
            isDone = await app.social.shareEarlier(shared)
            isSharing = false
        }
    }
}

/// Whether to say so when a friend answers. Asked once, where the user just
/// did something that somebody will answer.
struct NoticesQuestion: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let person = app.social.noticesQuestion {
            let isFriend = app.social.tie(with: person.id) == .friend
            VStack(alignment: .leading, spacing: Space.small) {
                Label(isFriend ? "Tell you when \(person.firstName) shares something?" : "Tell you when \(person.firstName) answers?", systemImage: "bell")
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.small) {
                    Button("Yes") { Task { await app.social.answerNotices(true) } }
                        .buttonStyle(.quietCapsule(.leaf))
                        .accessibilityIdentifier("notices-yes")
                    Button("Not now") { Task { await app.social.answerNotices(false) } }
                        .buttonStyle(.quietCapsule)
                        .accessibilityIdentifier("notices-no")
                }
            }
            .padding(.vertical, Space.row)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .fades()
        }
    }
}
