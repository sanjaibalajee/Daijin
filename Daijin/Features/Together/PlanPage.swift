import DaijinCore
import SwiftUI

/// One plan: when, where, and who is in. A guest answers it here, and whoever
/// made it picks the place, changes it or calls it off.
struct PlanPage: View {
    var id: SharedPlan.ID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var photos: [SharedPlan.Option.ID: [ViewedPhoto]] = [:]
    @State private var viewing: PhotoViewing?
    @State private var spotShown: SharedSpot?
    @State private var changing: TogetherRoute?
    @State private var event: PlanEvent?
    @State private var invitation: PlanInvitation?
    @State private var isChoosing = false
    @State private var isCallingOff = false
    @State private var isLeaving = false
    /// The user's own visit that came of it, once there is one.
    @State private var evening: Evening?
    @State private var hasLookedForEvening = false
    @State private var picks = 0
    /// Places liked here, until the plan itself says so.
    @State private var votes: Set<SharedPlan.Option.ID>?
    @State private var answers = 0
    @Namespace private var photoSpace

    private struct Evening: Equatable {
        var visit: Visit
        var place: Place
    }

    var body: some View {
        let plan = app.social.plan(id)
        ZStack {
            if let plan {
                page(plan)
            } else if app.social.me != nil {
                CatNote("This plan is no longer there", .goodbye, width: 200)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("plan-gone")
            }
        }
        .pageGround()
        .navigationTitle(plan.map { app.planWords.title($0.startsAt) } ?? "Plan")
        .navigationBarTitleDisplayMode(.inline)
        // It is the heading.
        .toolbar(removing: .title)
        .hasClose { dismiss() }
        .toolbar { if let plan { ToolbarItem(placement: .topBarTrailing) { menu(plan) } } }
        .bottomAction { VStack(spacing: 0) { if let plan { action(plan) } } }
        .photoViewer($viewing, in: photoSpace)
        .sheet(item: $spotShown) { SpotSheet(spot: $0) }
        .sheet(item: $event) { EventSheet(event: $0).ignoresSafeArea() }
        .sheet(item: $invitation) { SharePlanView(invitation: $0) }
        .togetherSheet($changing)
        .sensoryFeedback(Haptic.stamp, trigger: picks)
        .watchesFriends()
        .task(id: PhotosKey(plan?.options.map(\.spot) ?? [], app)) { await load(plan) }
    }

    private func page(_ plan: PlanItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.planWords.title(plan.startsAt))
                        .type(.display)
                        .shrinksToFit(.display, lines: 2)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("plan-title")
                    Text(app.planWords.moment(plan.startsAt)).type(.sub)
                }
                if plan.status == .cancelled {
                    CatNote("\(plan.isMine ? "You" : plan.owner.firstName) called this off", .umbrella)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Space.extraLarge)
                        .accessibilityIdentifier("plan-cancelled")
                } else {
                    places(plan)
                    PlanPeople(plan: plan, me: app.social.me?.session.userID)
                    if plan.hasBlockedPerson, !plan.isMine, !plan.isPast { blocked(plan) }
                    if plan.isWaiting {
                        Label("Not sent yet", systemImage: "clock").type(.sub).accessibilityIdentifier("plan-waiting")
                    }
                    if let evening { SameTableSection(visit: evening.visit, place: evening.place) }
                    if !plan.isPast { rows(plan) }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await app.social.refresh() }
    }

    // MARK: - Where

    /// The places to vote on, or the one it will be. Once that is settled it
    /// moves up and grows while the others go.
    private func places(_ plan: PlanItem) -> some View {
        let shown = plan.place.map { [$0] } ?? plan.options
        return VStack(alignment: .leading, spacing: Space.medium) {
            ForEach(shown) { option in
                PlanPlace(
                    option: option, photos: photos[option.id] ?? [], isChosen: plan.place != nil, isLiked: votes?.contains(option.id) ?? option.isVotedByMe,
                    space: photoSpace,
                    vote: plan.isPast ? nil : { vote(option, $0, in: plan) }
                ) { photo in
                    viewing = PhotoViewing(photos: photos[option.id] ?? [], first: photo)
                } openPlace: {
                    let spot = SharedSpot(option.spot)
                    if !app.showOnMap(spot) { spotShown = spot }
                }
                .fades()
            }
        }
        .motion(Motion.move, value: shown.map(\.id))
        .motion(Motion.move, value: plan.place?.id)
        .motion(Motion.fade, value: photos.mapValues { $0.map(\.id) })
    }

    /// Liking a place says In as well: nobody votes for an evening they skip.
    private func vote(_ option: PlanItem.Option, _ isOn: Bool, in plan: PlanItem) {
        var liked = votes ?? Set(plan.options.filter(\.isVotedByMe).map(\.id))
        if isOn { liked.insert(option.id) } else { liked.remove(option.id) }
        votes = liked
        say(.in, in: plan, votes: liked)
    }

    private func say(_ answer: SharedPlan.Answer, in plan: PlanItem, votes liked: Set<SharedPlan.Option.ID>) {
        answers += 1
        let mine = answers
        Task {
            await app.social.answer(plan.id, answer, votes: plan.options.map(\.id).filter(liked.contains))
            // The last tap has its answer: from here on the plan is right.
            if answers == mine { votes = nil }
        }
    }

    // MARK: - Doing

    @ViewBuilder
    private func action(_ plan: PlanItem) -> some View {
        if plan.status == .cancelled {
            EmptyView()
        } else if plan.isPast {
            // The evening itself: a photo makes it a visit, and the table finds itself.
            if hasLookedForEvening, evening == nil, plan.myAnswer == .in, app.calendar.isDate(plan.startsAt, inSameDayAs: app.social.clock) {
                WideButton("Take a photo") {
                    dismiss()
                    Task {
                        // The camera can't come up over a sheet that is still going.
                        try? await Task.sleep(for: .milliseconds(600))
                        app.startCapture()
                    }
                }
                .accessibilityIdentifier("plan-photo")
            }
        } else if !plan.isMine {
            PlanAnswers(answer: plan.myAnswer) { answer in
                let liked: Set<SharedPlan.Option.ID> = answer == .in ? votes ?? Set(plan.options.filter(\.isVotedByMe).map(\.id)) : []
                votes = liked
                say(answer, in: plan, votes: liked)
            }
        } else if plan.place == nil {
            WideButton("Choose the place") { isChoosing = true }
                .accessibilityIdentifier("plan-choose")
                .confirmationDialog("Where will it be?", isPresented: $isChoosing, titleVisibility: .visible) {
                    ForEach(plan.options.sorted { $0.voteCount > $1.voteCount }) { option in
                        Button(ballot(option)) {
                            Task { if await app.social.settle(plan.id, on: option.id) { picks += 1 } }
                        }
                    }
                }
        }
    }

    /// "Neithal, 2 votes"
    private func ballot(_ option: PlanItem.Option) -> String {
        let name = app.social.facts(SharedSpot(option.spot)).name
        return switch option.voteCount {
        case 0: name
        case 1: "\(name), 1 vote"
        default: "\(name), \(option.voteCount) votes"
        }
    }

    /// Somebody the user blocked would sit at the same table.
    private func blocked(_ plan: PlanItem) -> some View {
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.medium))
        return row {
            Label("Someone you blocked is in this plan", systemImage: "hand.raised")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Leave") { isLeaving = true }
                .buttonStyle(.quietCapsule)
                .accessibilityIdentifier("plan-blocked-leave")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan-blocked")
    }

    @ViewBuilder
    private func rows(_ plan: PlanItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let place = plan.place {
                let facts = app.social.facts(SharedSpot(place.spot))
                if let coordinate = facts.coordinate {
                    DirectionsButton(coordinate: coordinate, name: facts.name) {
                        ActionRow(symbol: "arrow.triangle.turn.up.right.diamond", title: "Directions")
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("plan-directions")
                }
                if plan.myAnswer == .in {
                    row("calendar.badge.plus", "Add to Calendar", "plan-calendar") { event = PlanEvent(plan, at: facts, calendar: app.calendar) }
                }
            }
            row("square.and.arrow.up", "Share", "plan-share") { invitation = PlanInvitation(plan, app) }
        }
    }

    private func row(_ symbol: String, _ title: String, _ identifier: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { ActionRow(symbol: symbol, title: title) }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func menu(_ plan: PlanItem) -> some View {
        if !plan.isPast, plan.status != .cancelled {
            Menu {
                if plan.isMine {
                    if plan.status == .open {
                        Button("Change", systemImage: "pencil") { changing = .newPlan(PlanStart(plan: plan.id)) }
                            .accessibilityIdentifier("plan-change")
                    }
                    Button("Call off", systemImage: "xmark.circle", role: .destructive) { isCallingOff = true }
                        .accessibilityIdentifier("plan-call-off")
                } else {
                    Button("Leave the plan", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isLeaving = true }
                        .accessibilityIdentifier("plan-leave")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More about this plan")
            .accessibilityIdentifier("plan-menu")
            .confirmationDialog("Call off this plan?", isPresented: $isCallingOff, titleVisibility: .visible) {
                Button("Call off", role: .destructive) { Task { if await app.social.callOff(plan.id) { dismiss() } } }
            } message: {
                Text("Everyone you asked sees that it’s off.")
            }
            .confirmationDialog("Leave this plan?", isPresented: $isLeaving, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { Task { if await app.social.leave(plan.id) { dismiss() } } }
            } message: {
                Text("You no longer see it. Only \(plan.owner.firstName) can ask you again.")
            }
        }
    }

    private func load(_ plan: PlanItem?) async {
        guard let plan else { return }
        for option in plan.options {
            let found = await app.photos(of: option.spot)
            guard !Task.isCancelled else { return }
            photos[option.id] = found
        }
        if plan.isPast, let journal = app.journal, let visits = try? await journal.visits(), let places = try? await journal.places() {
            let visit = plan.visit(among: visits, at: places)
            evening = visit.flatMap { visit in places.first { $0.id == visit.placeID }.map { Evening(visit: visit, place: $0) } }
            hasLookedForEvening = true
        }
        for option in plan.options { await app.social.lookUp(option.spot.applePlaceID) }
    }
}

/// "In" and "Can’t", side by side. Once said, the answer has a check and the
/// other one is still a tap away.
private struct PlanAnswers: View {
    var answer: SharedPlan.Answer?
    var say: (SharedPlan.Answer) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var ins = 0
    @State private var outs = 0

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.small))
        layout {
            button(.in, "In", isMain: answer != .out)
            button(.out, "Can’t", isMain: answer == .out)
        }
        .buttonBorderShape(.capsule)
        .motion(Motion.quick, value: answer)
        .sensoryFeedback(Haptic.cat, trigger: ins)
        .sensoryFeedback(Haptic.selection, trigger: outs)
    }

    @ViewBuilder
    private func button(_ its: SharedPlan.Answer, _ title: String, isMain: Bool) -> some View {
        let isSaid = answer == its
        let button = Button {
            guard !isSaid else { return }
            if its == .in { ins += 1 } else { outs += 1 }
            say(its)
        } label: {
            HStack(spacing: Space.small) {
                if isSaid { Image(systemName: "checkmark").fades() }
                Text(title)
            }
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, minHeight: Row.target - 14)
        }
        Group {
            if isMain { button.prominentAction() } else { button.buttonStyle(.quietCapsule) }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSaid ? .isSelected : [])
        .accessibilityIdentifier(its == .in ? "plan-in" : "plan-out")
    }
}

/// One of the places: small beside its name while it is voted on, and large
/// with everything there is to see of it once it is the one.
private struct PlanPlace: View {
    var option: PlanItem.Option
    var photos: [ViewedPhoto]
    var isChosen: Bool
    /// The user's own vote.
    var isLiked: Bool
    var space: Namespace.ID
    var vote: ((Bool) -> Void)?
    var openPhoto: (Visit.ID) -> Void
    var openPlace: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var votes = 0

    private static let small: CGFloat = 60
    private static let large: CGFloat = 168
    private static let most = 8

    var body: some View {
        let facts = app.social.facts(SharedSpot(option.spot))
        let isStacked = isChosen || typeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.row)) : AnyLayout(HStackLayout(alignment: .center, spacing: Space.row))
        layout {
            // Large and without a photo there would be nothing to look at.
            if !isChosen || !photos.isEmpty { pictures(facts) }
            HStack(spacing: Space.small) {
                Button(action: openPlace) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(facts.name).font(isChosen ? TextRole.title.font : TextRole.body.font.weight(.semibold))
                        Facts([facts.area, facts.category == .other ? nil : facts.category.name]).type(.sub)
                        // Under the name and not beside it, where each vote would take from its room.
                        if !isChosen, !option.voters.isEmpty {
                            PersonMarks(option.voters, side: 24).padding(.top, Space.half).motion(Motion.move, value: option.voters.map(\.id)).fades()
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("plan-place")
                if !isChosen { ballot(facts.name).fades() }
            }
        }
    }

    private func pictures(_ facts: SpotFacts) -> some View {
        let width = isChosen ? Self.large : Self.small
        return ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                if photos.isEmpty {
                    PlaceFace(facts: facts).frame(width: width)
                } else {
                    ForEach(photos.prefix(isChosen ? Self.most : 1)) { photo in
                        Button { openPhoto(photo.id) } label: {
                            MomentPhoto(moment: photo.moment, place: photo.place, radius: isChosen ? Radius.photo : Radius.thumbnail)
                        }
                        .buttonStyle(.plain)
                        .frame(width: width)
                        .photoSource(photo.id, in: space)
                        .accessibilityLabel(photo.author.map { "Photo by \($0.firstName), \(photo.place)" } ?? "Your photo, \(photo.place)")
                        .accessibilityHint("Opens the photo")
                        .accessibilityIdentifier("plan-photo-of-place")
                        .fades()
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(!isChosen)
        .contentMargins(.horizontal, isChosen ? Space.page : 0, for: .scrollContent)
        .frame(width: isChosen ? nil : width)
        // Large ones run to the screen's edges, and the first stands on the margin.
        .padding(.horizontal, isChosen ? -Space.page : 0)
    }

    /// The user's own vote.
    private func ballot(_ name: String) -> some View {
        ZStack {
            if let vote {
                Button {
                    votes += 1
                    vote(!isLiked)
                } label: {
                    Image(systemName: isLiked ? "checkmark.circle.fill" : "circle")
                        .type(.title)
                        .fontWeight(.regular)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(isLiked ? Tint.leaf.color : Color.secondaryInk)
                        .swapsSymbol(isLiked)
                        .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .sensoryFeedback(Haptic.selection, trigger: votes)
                .accessibilityLabel("Vote for \(name)")
                .accessibilityValue(option.voters.isEmpty ? "No votes" : "Voted for by \(PlanWords.list(option.voters.map(\.firstName)))")
                .accessibilityHint("Also says that you’re in")
                .accessibilityAddTraits(isLiked ? .isSelected : [])
                .accessibilityIdentifier("plan-vote")
            }
        }
    }
}

/// Who is in, who hasn't said and who can't, as circles and one sentence each.
/// Whoever answers goes over to the others.
private struct PlanPeople: View {
    var plan: PlanItem
    var me: SocialProfile.ID?
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var circles

    private static let most = 5
    private static let side: CGFloat = 40

    private struct Group: Identifiable {
        var id: String
        var answer: SharedPlan.Answer?
        var people: [SocialProfile]
    }

    private var groups: [Group] {
        [("in", SharedPlan.Answer.in), ("waiting", nil), ("out", .out)].map { name, answer in
            Group(id: name, answer: answer, people: plan.people.filter { $0.answer == answer }.map(\.profile))
        }.filter { !$0.people.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            ForEach(groups) { group in row(group).fades() }
            // Whom the user hid. The table is larger than what they see here.
            if plan.hiddenCount > 0 {
                Text("And \(plan.hiddenCount) more").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("plan-hidden-people")
            }
        }
        .motion(Motion.arrive, value: plan.people.map(\.answer))
        .motion(Motion.arrive, value: plan.people.map(\.id))
    }

    private func row(_ group: Group) -> some View {
        let others = group.people.filter { $0.id != me }
        let words = PlanWords.said(group.answer, others.map(\.firstName), andMe: others.count < group.people.count)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
        return Menu {
            // Also someone who isn't a friend: their page has their name, and Block and Report.
            ForEach(others) { person in Button(person.displayName) { app.social.show(person) } }
        } label: {
            layout {
                HStack(spacing: -Self.side * 0.25) {
                    ForEach(group.people.prefix(Self.most)) { person in
                        PersonMark(person.displayName, picture: person.avatarPath, side: Self.side)
                            // A rim of the page keeps two grays apart.
                            .overlay { Circle().strokeBorder(Color.ground, lineWidth: 2).padding(-2) }
                            .opacity(group.answer == .out ? 0.5 : 1)
                            .matchedGeometryEffect(id: person.id, in: circles)
                    }
                }
                Text(words)
                    .foregroundStyle(group.answer == .in ? Color.primary : Color.secondaryInk)
                    .contentTransition(.opacity)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: Row.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .allowsHitTesting(!others.isEmpty)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(others.isEmpty ? [] : .isButton)
        .accessibilityHint(others.isEmpty ? "" : "Opens one of their pages")
        .accessibilityIdentifier("plan-\(group.id)-people")
    }
}
